import Foundation

/// One sentence of a model answer and the passages it says it comes from.
public struct GroundedSentence: Equatable, Sendable {
    public var text: String
    public var passages: [Int]
    /// The sentence starts a new line in the answer.
    public var startsLine: Bool

    public init(text: String, passages: [Int], startsLine: Bool = false) {
        self.text = text
        self.passages = passages
        self.startsLine = startsLine
    }
}

/// Checks a model answer sentence by sentence against the passages it was given, before the student sees it.
/// The model's passage numbers are only a hint: a sentence stays when a passage really contains its words and
/// numbers, and gets that passage's number. What no passage supports is left out, the rest stays.
///
/// Known limit: this compares words and numbers, not meaning. A sentence that turns the note around with the same
/// words ("Die innere Ableitung darf man vergessen", a wrong sign in a formula) passes. That is why the chat shows
/// the line from the notes under the answer (`Verdict.grounded.quotes`).
public enum GroundedAnswer {
    /// Why one sentence was left out.
    public struct Dropped: Equatable, Sendable {
        public enum Reason: Equatable, Sendable {
            /// Fewer content words in common with the best passage than needed.
            case tooFewSharedWords(shared: Int, needed: Int)
            /// Numbers that the passages and the question don't contain.
            case unknownNumbers([String])
            /// Nothing to compare ("Ja, genau.", a formula that is not in the notes).
            case nothingToCompare
        }
        public var text: String
        public var reason: Reason
    }

    public enum Problem: Equatable, Sendable {
        case empty
        /// No sentence survived.
        case nothingSupported([Dropped])
    }

    public enum Verdict: Equatable, Sendable {
        /// Markers renumbered to `sources` ("[1] Folien Analysis, S. 4"); passages with the same citation share one.
        /// `quotes`: for each source, the line of the notes that supports the answer best.
        case grounded(text: String, sources: [String], quotes: [String], dropped: [Dropped], refs: [SourceRef])
        /// The model says the passages don't answer the question.
        case notCovered
        case rejected(Problem)
    }

    /// Plain text with markers like "[1]".
    public static func check(_ raw: String, prompt: GroundedPrompt) -> Verdict {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .rejected(.empty) }
        if hasNotCoveredMarker(text) { return .notCovered }
        return verdict(split(text, prompt: prompt), prompt: prompt)
    }

    /// Sentences with passage numbers (guided generation). No sentences: the passages don't answer the question.
    public static func check(_ sentences: [GroundedSentence], prompt: GroundedPrompt) -> Verdict {
        guard !sentences.isEmpty else { return .notCovered }
        let units = sentences.flatMap { s -> [GroundedSentence] in
            // The model may still write "[1]" into the text, or several sentences into one field.
            var parts = split(s.text, prompt: prompt)
            for i in parts.indices { parts[i].passages += s.passages }
            if !parts.isEmpty, s.startsLine { parts[0].startsLine = true }
            return parts
        }
        guard !units.isEmpty else { return .rejected(.empty) }
        if units.contains(where: { hasNotCoveredMarker($0.text) }) { return .notCovered }
        return verdict(units, prompt: prompt)
    }

    // MARK: Verdict

    private static func verdict(_ units: [GroundedSentence], prompt: GroundedPrompt) -> Verdict {
        var dropped: [Dropped] = []
        var sources: [String] = []
        var places: [SourceRef?] = []
        var quotes: [String] = []
        var out = ""
        var grounded = 0
        for u in units {
            var mark = ""
            if isHeading(u.text), headingIsFromNotes(u.text, prompt: prompt) {
                // "Kettenregel:" needs no number.
            } else {
                switch support(for: u, prompt: prompt) {
                case let .failure(reason):
                    dropped.append(Dropped(text: u.text, reason: reason.reason))
                    continue
                case let .success(numbers):
                    grounded += 1
                    var marks: [Int] = []
                    for n in numbers {
                        let p = prompt.passages[n - 1]
                        let quote = bestLine(for: u.text, in: p.text)
                        let k: Int
                        if let i = sources.indices.first(where: { sources[$0] == p.citation && places[$0] == p.ref }) {
                            k = i + 1
                            // The same source for another sentence: show that line as well, two at most.
                            if !quotes[i].contains(quote), !quotes[i].contains("\n") { quotes[i] += "\n" + quote }
                        } else {
                            sources.append(p.citation)
                            places.append(p.ref)
                            quotes.append(quote)
                            k = sources.count
                        }
                        if !marks.contains(k) { marks.append(k) }
                    }
                    mark = marks.map { "[\($0)]" }.joined()
                }
            }
            if !out.isEmpty { out += u.startsLine ? "\n" : " " }
            out += insert(mark, into: u.text)
        }
        guard grounded > 0 else {
            let all = units.map(\.text).joined(separator: " ")
            return saysNotCovered(all) ? .notCovered : .rejected(.nothingSupported(dropped))
        }
        let numbered = sources.enumerated().map { "[\($0.offset + 1)] \($0.element)" }
        return .grounded(text: out, sources: numbered, quotes: quotes, dropped: dropped, refs: places.contains(nil) ? [] : places.compactMap { $0 })
    }

    /// "… Ableitung." + "[1]" → "… Ableitung [1]."
    private static func insert(_ mark: String, into s: String) -> String {
        guard !mark.isEmpty else { return s }
        let end = s.reversed().prefix { ".!?:".contains($0) }.count
        return s.dropLast(end) + " " + mark + s.suffix(end)
    }

    // MARK: Support

    private struct NoSupport: Error { var reason: Dropped.Reason }

    /// The passages that carry a sentence: the ones the model named, together; otherwise any single passage.
    private static func support(for u: GroundedSentence, prompt: GroundedPrompt) -> Result<[Int], NoSupport> {
        var named: [Int] = []
        for n in u.passages where n >= 1 && n <= prompt.passages.count && !named.contains(n) { named.append(n) }
        var firstFailure: Dropped.Reason?
        var best: (reason: Dropped.Reason, shared: Int)?
        if !named.isEmpty {
            switch compare(u.text, with: named, prompt: prompt) {
            case .success:
                // Keep only the numbers that contribute something.
                let words = contentWords(u.text), numbers = numbers(u.text)
                let useful = named.filter { n in
                    let p = prompt.passages[n - 1]
                    return !words.isDisjoint(with: passageWords(p)) || !numbers.isDisjoint(with: self.numbers(p.text))
                }
                return .success(useful.isEmpty ? named : useful)
            case let .failure(f): firstFailure = f.reason
            }
        }
        var found: (n: Int, shared: Int)?
        for p in prompt.passages {
            switch compare(u.text, with: [p.number], prompt: prompt) {
            case let .success(shared):
                if shared > (found?.shared ?? -1) { found = (p.number, shared) }
            case let .failure(f):
                if case let .tooFewSharedWords(shared, _) = f.reason {
                    if shared > (best?.shared ?? -1) { best = (f.reason, shared) }
                } else if best == nil { best = (f.reason, -1) }
            }
        }
        if let found { return .success([found.n]) }
        return .failure(NoSupport(reason: firstFailure ?? best?.reason ?? .nothingToCompare))
    }

    /// Every number of the sentence must be in the passages (or the question), and at least half of its content
    /// words, two or more. Words that only repeat the question don't count either way. A sentence without words
    /// (a formula) must be in the passage literally. The result is the number of shared words.
    private static func compare(_ sentence: String, with ns: [Int], prompt: GroundedPrompt) -> Result<Int, NoSupport> {
        let passages = ns.map { prompt.passages[$0 - 1] }
        let there = passages.reduce(into: Set<String>()) { $0.formUnion(passageWords($1)) }
        let known = passages.reduce(into: numbers(prompt.question)) { $0.formUnion(numbers($1.text)) }
        let strange = numbers(sentence).subtracting(known)
        guard strange.isEmpty else { return .failure(NoSupport(reason: .unknownNumbers(strange.sorted()))) }

        let all = contentWords(sentence)
        let material = passages.map { squeezed($0.text) }
        // A formula copied from the notes counts like two shared words.
        let copied = formulas(sentence).filter { f in material.contains { $0.contains(f) } }.count
        let shared = all.intersection(there).count + copied * 2
        let counted = all.filter { there.contains($0) || !contentWords(prompt.question).contains($0) }.count
        if counted == 0 {
            let formula = squeezed(sentence)
            let literal = copied > 0 || (formula.count >= 3 && material.contains { $0.contains(formula) })
            return literal ? .success(1) : .failure(NoSupport(reason: .nothingToCompare))
        }
        let needed = max(2, (counted + 1) / 2)
        return shared >= needed ? .success(shared) : .failure(NoSupport(reason: .tooFewSharedWords(shared: shared, needed: needed)))
    }

    /// Words that carry no content of the notes in an explanation.
    static let fillers: Set<String> = [
        "dann", "also", "dabei", "damit", "dazu", "daher", "deshalb", "dass", "wenn", "weil", "aber", "sowie", "beim",
        "vom", "diese", "dieser", "dieses", "diesen", "einer", "einem", "eines", "dein", "deine", "deinen", "dich", "dir",
        "sein", "seine", "ihre", "ihr", "sie", "hat", "haben", "wurde", "wurden", "war", "muss", "musst", "müssen", "kannst",
        "können", "soll", "sollst", "darf", "darfst", "dürfen", "nur", "sehr", "immer", "oft", "häufig", "hier", "dort",
        "nach", "vor", "über", "unter", "durch", "als", "zuerst", "danach", "schließlich", "jeweils", "beispiel",
        "beispielsweise", "laut", "stelle", "stellen", "notiz", "notizen", "kein", "keine", "keinen", "nie", "ohne",
    ]

    static func contentWords(_ s: String) -> Set<String> {
        Set(NotesSearchTutor.terms(s).filter { w in !fillers.contains(w) && w.contains(where: \.isLetter) }
            .map(NotesSearchTutor.stem))
    }

    /// The note's title counts as part of the passage: "Kettenregel" may stand only there.
    private static func passageWords(_ p: GroundedPassage) -> Set<String> {
        contentWords(p.text).union(contentWords(p.citation))
    }

    /// "4" for "4", "⁴" and "₄".
    static func numbers(_ s: String) -> Set<String> {
        Set(plainDigits(s).components(separatedBy: CharacterSet(charactersIn: "0123456789").inverted).filter { !$0.isEmpty })
    }

    /// Superscript and subscript digits as numbers of their own: "3x²" has 3 and 2, "10²" has 10 and 2.
    private static func plainDigits(_ s: String) -> String {
        let raised = Array("⁰¹²³⁴⁵⁶⁷⁸⁹"), lowered = Array("₀₁₂₃₄₅₆₇₈₉")
        var out = ""
        var inRaised = false
        for ch in s {
            if let d = raised.firstIndex(of: ch) ?? lowered.firstIndex(of: ch) {
                out += (inRaised ? "" : "^") + String(d)
                inRaised = true
            } else {
                if inRaised, ch.isNumber { out += " " }
                inRaised = false
                out.append(ch)
            }
        }
        return out
    }

    private static func squeezed(_ s: String) -> String {
        plainDigits(s).lowercased().filter { !$0.isWhitespace }.trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!?"))
    }

    /// Runs of signs, digits and short names ("4·(3x² + 1)³ · 6x"), squeezed; five characters or more.
    private static func formulas(_ s: String) -> [String] {
        var out: [String] = [], run = ""
        func close() {
            let f = squeezed(run)
            if f.count >= 5, f.contains(where: { !$0.isLetter }) { out.append(f) }
            run = ""
        }
        for part in s.split(whereSeparator: \.isWhitespace) {
            let isWord = part.split(whereSeparator: { !$0.isLetter }).contains { $0.count >= 3 }
            let isSmallWord = part.count >= 2 && part.allSatisfy { $0.isLetter || $0 == "," }
            if isWord || isSmallWord { close() } else { run += part }
        }
        close()
        return out
    }

    /// The line of a passage that shares the most with the sentence, cut to a readable length.
    static func bestLine(for sentence: String, in passage: String) -> String {
        let words = contentWords(sentence), nums = numbers(sentence)
        var best = "", bestScore = -1
        for line in passage.components(separatedBy: "\n") where !line.isEmpty {
            let score = contentWords(line).intersection(words).count * 2 + numbers(line).intersection(nums).count
            if score > bestScore { best = line; bestScore = score }
        }
        return best.count > 200 ? String(best.prefix(200)) + "…" : best
    }

    // MARK: Headings and "not covered"

    private static func isHeading(_ s: String) -> Bool {
        guard let last = s.last, !".!?".contains(last) else { return false }
        return numbers(s).isEmpty && s.split(whereSeparator: \.isWhitespace).count < 4
    }

    private static func headingIsFromNotes(_ s: String, prompt: GroundedPrompt) -> Bool {
        let words = contentWords(s)
        let known = prompt.passages.reduce(into: contentWords(prompt.question)) { $0.formUnion(passageWords($1)) }
        return !words.isEmpty && words.isSubset(of: known)
    }

    private static func hasNotCoveredMarker(_ s: String) -> Bool {
        s.uppercased().replacingOccurrences(of: " ", with: "_").contains(GroundedPrompt.notCoveredMarker)
    }

    static func saysNotCovered(_ text: String) -> Bool {
        let t = text.lowercased()
        let phrases = ["steht nicht in", "steht nichts", "nicht in deinen notizen", "nicht in den notizen", "nicht in den stellen",
                       "keine informationen", "keine angaben", "enthalten keine", "enthalten nichts"]
        return text.count < 400 && phrases.contains { t.contains($0) }
    }

    // MARK: Splitting

    /// Sentences without their markers. A marker inside a sentence or right after it belongs to that sentence; one
    /// at the start of a line, or after a sentence that already has a number, belongs to the sentence behind it.
    static func split(_ text: String, prompt: GroundedPrompt) -> [GroundedSentence] {
        var out: [GroundedSentence] = []
        for line in text.components(separatedBy: "\n") {
            var units: [GroundedSentence] = []
            var pending: [Int] = []
            var rest = Substring(line)
            var groups = citationGroups(in: line, prompt: prompt)[...]
            var current = "", numbers: [Int] = []
            func close() {
                let t = current.trimmingCharacters(in: .whitespaces)
                if t.contains(where: { $0.isLetter || $0.isNumber }) {
                    units.append(GroundedSentence(text: tidy(t), passages: numbers, startsLine: units.isEmpty))
                    numbers = []
                }
                current = ""
            }
            while !rest.isEmpty {
                if let g = groups.first, rest.startIndex == g.range.lowerBound {
                    let begun = current.contains { $0.isLetter || $0.isNumber }
                    if begun { numbers += g.numbers }
                    else if let last = units.indices.last, units[last].passages.isEmpty { units[last].passages = g.numbers }
                    else { pending = g.numbers }
                    rest = rest[g.range.upperBound...]
                    groups = groups.dropFirst()
                    continue
                }
                let ch = rest.removeFirst()
                if !pending.isEmpty, ch.isLetter || ch.isNumber { numbers += pending; pending = [] }
                current.append(ch)
                if ".!?".contains(ch), rest.first.map(\.isWhitespace) ?? true || groups.first?.range.lowerBound == rest.startIndex,
                   ch != "." || !endsInAbbreviation(current) { close() }
            }
            close()
            out += units
        }
        return out
    }

    /// "z. B.", "S.", "3.", "bzw." don't end a sentence.
    private static func endsInAbbreviation(_ s: String) -> Bool {
        let word = s.dropLast().split(whereSeparator: { $0.isWhitespace || $0 == "(" }).last.map(String.init) ?? ""
        let known: Set<String> = ["bzw", "ca", "vgl", "usw", "nr", "kap", "abs", "art", "dr", "hr", "fr", "evtl", "ggf", "bspw", "sog"]
        return (word.count == 1 && word.first!.isLetter && !"xyzn".contains(word)) || word == "z" ||
            (!word.isEmpty && word.count <= 2 && word.allSatisfy(\.isNumber)) || known.contains(word.lowercased())
    }

    /// What a removed marker leaves behind: double spaces, a space before the full stop, a bare "Laut".
    private static func tidy(_ s: String) -> String {
        var t = s.split(separator: " ").joined(separator: " ")
        for (a, b) in [(" .", "."), (" ,", ","), (" !", "!"), (" ?", "?"), (" :", ":"), (" ;", ";")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        // "Laut [2] vergisst man …" → "Laut deinen Notizen vergisst man …"
        for w in ["Laut ", "laut "] where t.hasPrefix(w) || t.contains(" " + w) {
            guard let r = t.range(of: w), let next = t[r.upperBound...].first, next.isLowercase,
                  !["dein", "den ", "der ", "dem "].contains(where: { t[r.upperBound...].hasPrefix($0) }) else { continue }
            t.replaceSubrange(r, with: w + "deinen Notizen ")
        }
        return t
    }

    struct Group {
        var range: Range<String.Index>
        var numbers: [Int]
    }

    /// "[1]", "[2][3]", "[1, 2]", "[Stelle 2]", "(Stelle 2)". Not a bare "Stelle 2": in maths that is a position
    /// ("an der Stelle 2"), not a citation. Neighbouring markers ("[1] [2]") form one
    /// group. A bracket that is literally in the passages or the question ("[1, 3]" as an interval) is not a citation.
    static func citationGroups(in text: String, prompt: GroundedPrompt) -> [Group] {
        let num = #"(?:stellen?\s*)?\d+"#
        let list = #"\#(num)(?:\s*(?:,|;|und|&)\s*\#(num))*"#
        let pattern = #"\[\s*\#(list)\s*\]|\(\s*stellen?\s+\d+(?:\s*(?:,|;|und)\s*\d+)*\s*\)"#
        let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        let digits = try! NSRegularExpression(pattern: #"\d+"#)
        let material = prompt.passages.map(\.text).joined(separator: "\n") + "\n" + prompt.question
        var groups: [Group] = []
        for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            let found = String(text[r])
            let numbers = digits.matches(in: found, range: NSRange(found.startIndex..., in: found)).compactMap {
                Range($0.range, in: found).flatMap { Int(found[$0]) }
            }
            if numbers.count > 1, material.contains(found) { continue }
            if let last = groups.last,
               text[last.range.upperBound..<r.lowerBound].allSatisfy({ $0.isWhitespace || $0 == "," || $0 == ";" }) {
                groups[groups.count - 1] = Group(range: last.range.lowerBound..<r.upperBound, numbers: last.numbers + numbers)
            } else {
                groups.append(Group(range: r, numbers: numbers))
            }
        }
        return groups
    }
}
