/// Words of an answer: lower case, umlauts written out, with a flag where a clause ends.
public struct Tokens: Sendable {
    public var words: [String] = []
    public var breaks: [Bool] = []
    /// A sentence ends after this word, not only a clause.
    var stops: [Bool] = []
    /// Extra meanings per word, filled in by a lexicon.
    var aliases: [[String]] = []

    public init(_ raw: String) {
        let c = Array(foldGerman(raw).unicodeScalars)
        func digit(_ i: Int) -> Bool { c.indices.contains(i) && ("0"..."9").contains(c[i]) }
        var word = ""
        func isWord(_ s: Unicode.Scalar) -> Bool { ("a"..."z").contains(s) || ("0"..."9").contains(s) }
        for i in c.indices {
            if isWord(c[i]) { word.unicodeScalars.append(c[i]); continue }
            if c[i] == ".", digit(i - 1), digit(i + 1), digit(i + 2), digit(i + 3) { continue }  // 2.900
            if !word.isEmpty { words.append(word); breaks.append(false); stops.append(false); word = "" }
            if ".,;:!?".unicodeScalars.contains(c[i]), !words.isEmpty { breaks[breaks.count - 1] = true }
            if ".;!?".unicodeScalars.contains(c[i]), !words.isEmpty, !Self.abbreviations.contains(words.last!) { stops[stops.count - 1] = true }
        }
        if !word.isEmpty { words.append(word); breaks.append(false); stops.append(false) }
        aliases = Array(repeating: [], count: words.count)
    }
    private static let abbreviations: Set = ["abs", "nr", "s", "z", "b", "i", "v"]

    func slice(_ r: Range<Int>) -> Tokens {
        var out = self
        out.words = Array(words[r]); out.breaks = Array(breaks[r]); out.stops = Array(stops[r]); out.aliases = Array(aliases[r])
        return out
    }
}

func foldGerman(_ s: String) -> String {
    var out = ""
    for ch in s.lowercased().unicodeScalars {
        switch ch {
        case "ä": out += "ae"
        case "ö": out += "oe"
        case "ü": out += "ue"
        case "ß": out += "ss"
        default: out.unicodeScalars.append(ch)
        }
    }
    return out
}

enum GermanCue {
    static let negation: Set = ["nicht", "kein", "keine", "keinen", "keinem", "keiner", "keines", "nie", "niemals", "ohne",
                                "unwirksam", "kontraindiziert", "vermeiden", "verboten", "falsch", "tabu"]
    static let contrast: Set = ["sondern", "aber", "doch", "jedoch", "dafuer", "stattdessen"]
    static let correction: Set = ["korrigiere", "korrektur", "quatsch", "vielmehr", "streichen", "zurueck", "irrtum", "stimmt"]
}

/// One pattern: word beginnings separated by spaces. a|b alternatives, *x contains x, NEG demands a negation.
/// Numbers and stems of up to three letters must match exactly.
struct Pattern {
    let parts: [[String]]
    let wantsNegation, containsNegation: Bool
    init(_ raw: String) {
        wantsNegation = raw.contains("NEG")
        let cleaned = wantsNegation ? raw.split(separator: " ").filter { $0 != "NEG" }.joined(separator: " ") : raw
        parts = foldGerman(cleaned).split(separator: " ").map { $0.split(separator: "|").map(String.init) }
        containsNegation = !wantsNegation && parts.joined().contains { GermanCue.negation.contains($0) }
    }
}

func stemMatches(_ stems: [String], _ word: String) -> Bool {
    stems.contains { s in
        if s.hasPrefix("*") { return word.contains(String(s.dropFirst())) }
        if s.count <= 3 || s.contains(where: \.isNumber) { return word == s }
        return word.hasPrefix(s)
    }
}

enum Window { static let point = 14, error = 8 }

func firstMatch(_ patterns: [String], in t: Tokens, strict: Bool, ignoreNegation: Bool = false) -> Int? {
    for p in patterns { if let e = match(Pattern(p), in: t, strict: strict, ignoreNegation: ignoreNegation) { return e } }
    return nil
}

private func match(_ p: Pattern, in t: Tokens, strict: Bool, ignoreNegation: Bool) -> Int? {
    spans(p, in: t, strict: strict).first { p.containsNegation || ignoreNegation || negated(t, $0.from, $0.to) == p.wantsNegation }?.to
}

/// Every place where all parts of a pattern are found.
func spans(_ p: Pattern, in t: Tokens, strict: Bool) -> [(from: Int, to: Int)] {
    let n = t.words.count, window = strict ? Window.error : Window.point
    var out: [(from: Int, to: Int)] = []
    func hit(_ k: Int, _ i: Int) -> Bool { stemMatches(p.parts[k], t.words[i]) || t.aliases[i].contains { stemMatches(p.parts[k], $0) } }
    for i in 0..<n {
        // Strict patterns run in order and stay inside one clause. Loose ones only have to be close together.
        guard let first = strict ? (hit(0, i) ? 0 : nil) : p.parts.indices.first(where: { hit($0, i) }) else { continue }
        var end = i, ok = true
        for k in p.parts.indices where k != first && ok {
            ok = false
            var j = strict ? end + 1 : i
            while j < min(n, i + window) {
                if strict && t.breaks[j - 1] { break }
                if hit(k, j) { ok = true; end = max(end, j); break }
                j += 1
            }
        }
        if ok { out.append((i, end)) }
    }
    return out
}

func negated(_ t: Tokens, _ from: Int, _ to: Int) -> Bool {
    if (from...to).contains(where: { GermanCue.negation.contains(t.words[$0]) }) { return true }
    var i = from - 1
    while i >= max(0, from - 4) {
        if t.breaks[i] || GermanCue.contrast.contains(t.words[i]) { break }
        if GermanCue.negation.contains(t.words[i]) { return true }
        i -= 1
    }
    i = to + 1
    while i <= min(t.words.count - 1, to + 5) {
        if t.breaks[i - 1] || GermanCue.contrast.contains(t.words[i]) { break }
        if GermanCue.negation.contains(t.words[i]) { return true }
        i += 1
    }
    return false
}
