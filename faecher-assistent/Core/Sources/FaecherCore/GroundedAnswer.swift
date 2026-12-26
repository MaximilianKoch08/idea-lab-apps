import Foundation

/// Checks a model answer against the passages it was given, before the student sees it.
public enum GroundedAnswer {
    public enum Problem: Equatable, Sendable {
        case empty
        /// No passage number anywhere.
        case noCitation
        /// Numbers that were not in the prompt ("[7]" with 3 passages).
        case unknownPassage([Int])
        /// The sentence before the number shares no word or number with that passage.
        case unsupported([Int])
        /// More sentences without a number than with one.
        case mostlyUncited
    }

    public enum Verdict: Equatable, Sendable {
        /// Markers renumbered to `sources` ("[1] Folien Analysis, S. 4"); passages with the same citation share one.
        case grounded(text: String, sources: [String], uncitedSentences: Int)
        /// The model says the passages don't answer the question.
        case notCovered
        case rejected(Problem)
    }

    struct Group {
        var range: Range<String.Index>
        var numbers: [Int]
    }

    public static func check(_ raw: String, prompt: GroundedPrompt) -> Verdict {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .rejected(.empty) }
        let flat = text.uppercased().replacingOccurrences(of: " ", with: "_")
        if flat.contains(GroundedPrompt.notCoveredMarker) { return .notCovered }

        let groups = citationGroups(in: text, prompt: prompt)
        guard !groups.isEmpty else { return saysNotCovered(text) ? .notCovered : .rejected(.noCitation) }

        let count = prompt.passages.count
        let unknown = Set(groups.flatMap(\.numbers).filter { $0 < 1 || $0 > count })
        guard unknown.isEmpty else { return .rejected(.unknownPassage(unknown.sorted())) }

        // Each number must share at least one word or number with the text it stands behind.
        var unsupported: [Int] = []
        var start = text.startIndex
        var previous = Set<String>()
        var uncited = 0
        for g in groups {
            let chunk = String(text[start..<g.range.lowerBound])
            var tokens = supportTokens(chunk)
            if tokens.isEmpty { tokens = previous }
            for n in g.numbers where tokens.isDisjoint(with: supportTokens(prompt.passages[n - 1].text)) {
                unsupported.append(n)
            }
            // Sentences in the chunk before the one the number belongs to carry no number of their own.
            uncited += max(0, sentences(chunk).count - 1)
            previous = tokens
            start = g.range.upperBound
        }
        uncited += sentences(String(text[start...])).count
        guard unsupported.isEmpty else { return .rejected(.unsupported(Array(Set(unsupported)).sorted())) }
        guard uncited <= groups.count else { return .rejected(.mostlyUncited) }

        // Renumber: one source per distinct citation, in order of first use.
        var sources: [String] = []
        var out = ""
        start = text.startIndex
        for g in groups {
            out += text[start..<g.range.lowerBound]
            var marks: [Int] = []
            for n in g.numbers {
                let c = prompt.passages[n - 1].citation
                if !sources.contains(c) { sources.append(c) }
                let k = sources.firstIndex(of: c)! + 1
                if !marks.contains(k) { marks.append(k) }
            }
            out += marks.map { "[\($0)]" }.joined()
            start = g.range.upperBound
        }
        out += text[start...]
        let numbered = sources.enumerated().map { "[\($0.offset + 1)] \($0.element)" }
        return .grounded(text: out, sources: numbered, uncitedSentences: uncited)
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

    /// Stemmed words (3+ letters, no stop words) and numbers.
    static func supportTokens(_ s: String) -> Set<String> {
        var out = Set(NotesSearchTutor.terms(s).map(NotesSearchTutor.stem))
        for part in s.components(separatedBy: CharacterSet.decimalDigits.inverted) where !part.isEmpty { out.insert(part) }
        return out
    }

    /// Sentences of four words or more (shorter pieces are "z. B." fragments, greetings, list labels).
    static func sentences(_ s: String) -> [String] {
        var out: [String] = []
        var current = ""
        for ch in s {
            current.append(ch)
            if ch == "." || ch == "!" || ch == "?" || ch == "\n" {
                out.append(current)
                current = ""
            }
        }
        out.append(current)
        return out.filter { $0.split(whereSeparator: { $0.isWhitespace }).filter { $0.contains(where: \.isLetter) }.count >= 4 }
    }

    static func saysNotCovered(_ text: String) -> Bool {
        let t = text.lowercased()
        let phrases = ["steht nicht in", "steht nichts", "nicht in deinen notizen", "nicht in den notizen", "nicht in den stellen",
                       "keine informationen", "keine angaben", "enthalten keine", "enthalten nichts"]
        return text.count < 400 && phrases.contains { t.contains($0) }
    }
}
