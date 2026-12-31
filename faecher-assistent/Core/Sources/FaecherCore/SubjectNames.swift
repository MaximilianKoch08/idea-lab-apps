import Foundation

/// Finds the student's subjects in a question: "Matheklausur", "in Technischer Mechanik", "TM", "Analysis 2".
enum SubjectNames {
    struct Token { var text: Substring; var lower: String; var range: Range<String.Index> }

    struct Hit {
        var subject: Subject
        /// Which words of the question.
        var range: Range<Int>
        /// 3: the name itself or another name for it, 2: without course level or number, 1: one word of it.
        var quality: Int
        /// "Matheklausur": the rest of the word.
        var tail: String?
        /// Clearly the subject, not just a word that looks the same ("in Geschichte", not "in der Geschichte von Effi").
        var isClear = false
    }

    static func tokens(_ s: String) -> [Token] {
        var out: [Token] = [], start: String.Index?
        for i in s.indices {
            let isWord = s[i].isLetter || s[i].isNumber
            if isWord, start == nil { start = i }
            if !isWord, let a = start { out.append(Token(text: s[a..<i], lower: s[a..<i].lowercased(), range: a..<i)); start = nil }
        }
        if let a = start { out.append(Token(text: s[a...], lower: s[a...].lowercased(), range: a..<s.endIndex)) }
        return out
    }

    /// What students call the same subject.
    private static let same: [Set<String>] = [
        ["mathe", "mathematik", "math"], ["deutsch"], ["englisch"], ["bio", "biologie"], ["chemie", "chemi"], ["physik"], ["geschichte"], ["informatik", "info"],
        ["erdkunde", "geographie", "geografie", "geo"], ["politik", "powi", "sowi", "sozialkunde", "gemeinschaftskunde"], ["französisch", "franz"], ["spanisch"], ["latein"],
        ["kunst"], ["musik"], ["sport"], ["religion", "reli"], ["ethik"], ["philosophie", "philo"], ["wirtschaft", "wr"], ["pädagogik"], ["psychologie"], ["italienisch"], ["russisch"], ["griechisch"],
    ]
    static func isSchoolSubject(_ w: String) -> Bool { same.contains { $0.contains(w) } }

    private static let levels: Set<String> = ["lk", "gk", "ea", "ga", "leistungskurs", "grundkurs", "leistungsfach", "basisfach", "kurs", "profil"]
    private static let small: Set<String> = ["in", "im", "zu", "an", "am", "ab", "so", "da", "du", "er", "es", "um", "ob", "wo", "ja", "wer", "was", "der", "die", "das", "und", "ist", "wir", "ich", "mit", "von", "für", "auf", "aus", "bei", "hat", "sie", "uns", "ein"]
    private static let vague: Set<String> = ["einführung", "grundlagen", "theorie", "methoden", "übung", "seminar", "vorlesung", "projekt", "praktikum", "neue", "allgemeine"]
    private static let tails: Set<String> = ["klausur", "klausuren", "test", "tests", "arbeit", "abgabe", "abgaben", "referat", "hausaufgabe", "hausaufgaben", "heft", "unterricht", "stunde", "skript",
                                             "folien", "blatt", "übungsblatt", "prüfung", "prüfungen", "note", "noten", "dateien", "termin", "termine", "stoff", "notizen", "vorlesung", "übung", "lk", "gk"]
    private static let before: Set<String> = ["in", "für", "aus", "zu", "von", "bei", "fach"]

    private static func number(_ w: String) -> Int? { ["i": 1, "ii": 2, "iii": 3, "iv": 4, "v": 5][w] ?? (w.count <= 2 ? Int(w) : nil) }

    /// "technischer" and "technische"
    private static func base(_ w: String) -> String {
        guard w.count >= 6, let end = ["en", "er", "es", "em", "e"].first(where: w.hasSuffix) else { return w }
        return String(w.dropLast(end.count))
    }

    private struct Name { var words: [String]; var quality: Int; var isCode = false }

    private static func names(_ s: Subject) -> (all: [Name], number: Int?) {
        let full = CalendarImporter.tokens(s.name)
        var out = [Name(words: full, quality: 3)]
        for a in s.aliases { let w = CalendarImporter.tokens(a); if !w.isEmpty { out.append(Name(words: w, quality: 3, isCode: w.count == 1 && w[0].count <= 2)) } }
        let core = full.filter { !levels.contains($0) && number($0) == nil }
        if !core.isEmpty { out.append(Name(words: core, quality: 2)) }
        var single = core.count == 1 ? core : []
        if core.count > 1 {
            single = core.filter { w in w.count >= 5 && !vague.contains(w) && !(w != core.last && ["e", "er", "es", "en"].contains { w.hasSuffix($0) }) }
        }
        for w in single {
            if core.count > 1 { out.append(Name(words: [w], quality: 1)) }
            for other in same.first(where: { $0.contains(w) }) ?? [] where other != w { out.append(Name(words: [other], quality: core.count > 1 ? 1 : 2)) }
        }
        return (out.filter { !$0.words.isEmpty }, full.compactMap(number).last)
    }

    /// The best hit for each place: "Analysis 2" is not also Analysis 1.
    static func hits(in question: String, subjects: [Subject]) -> [Hit] {
        let words = tokens(question), isShouting = question == question.uppercased()
        var found: [Hit] = []
        for s in subjects {
            let (all, ownNumber) = names(s)
            for i in words.indices {
                var best: Hit?
                func offer(_ n: Int, _ quality: Int, tail: String? = nil) {
                    // "Analysis 3" is none of "Analysis 1" and "Analysis 2".
                    var n = n
                    if let ownNumber, quality < 3, i + n < words.count, let asked = number(words[i + n].lower), words[i + n].lower != "i" || words[i + n].text == "I" {
                        if asked != ownNumber { return }
                        n += 1
                    }
                    if (n, quality) > (best.map { ($0.range.count, $0.quality) } ?? (0, 0)) { best = Hit(subject: s, range: i..<i + n, quality: quality, tail: tail) }
                }
                for name in all {
                    let w = name.words
                    if i + w.count <= words.count, zip(words[i...], w).allSatisfy({ t, n in t.lower == n || w.count > 1 && base(t.lower) == base(n) }),
                       !name.isCode || words[i].text == words[i].text.uppercased() || !small.contains(w[0]) { offer(w.count, name.quality) }
                    if w.count == 1, w[0].count >= 3, words[i].lower.hasPrefix(w[0]) {
                        let tail = String(words[i].lower.dropFirst(w[0].count))
                        if tails.contains(tail) { offer(1, name.quality, tail: tail) }
                    }
                }
                // "MA": only in capitals, the app made it up itself.
                if best == nil, !isShouting, words[i].text.count >= 2, words[i].text == s.short.uppercased()[...], words[i].text.allSatisfy(\.isLetter) { offer(1, 2) }
                if let best { found.append(best) }
            }
        }
        // The longest, then the best match wins where they overlap. Two that fit equally well both count.
        found = found.filter { h in
            !found.contains { o in o.range.overlaps(h.range) && (o.range.count, o.quality) > (h.range.count, h.quality) }
        }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        // "Was heißt das auf Deutsch?"
        found.removeAll { $0.range.lowerBound > 0 && words[$0.range.lowerBound - 1].lower == "auf" }

        var clear: Set<Int> = []
        for i in found.indices {
            let r = found[i].range, previous = r.lowerBound > 0 ? words[r.lowerBound - 1].lower : ""
            let next = r.upperBound < words.count ? words[r.upperBound].lower : ""
            let joined = ["und", "oder"].contains(previous) && clear.contains(r.lowerBound - 2)
            found[i].isClear = found[i].tail != nil || (r.count > 1 && found[i].quality >= 2) || before.contains(previous) || tails.contains(next) || joined || words.count == r.count
            if found[i].isClear { clear.formUnion(r) }
        }
        return found
    }

    /// "Was kommt in der Matheklausur dran?" → "Was kommt in der Klausur dran?": the name says where to look, not what for.
    static func without(_ hits: [Hit], _ question: String) -> String {
        let words = tokens(question)
        var out = question
        for h in hits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            var first = h.range.lowerBound
            if let tail = h.tail {
                out.replaceSubrange(words[first].range, with: tail.prefix(1).uppercased() + tail.dropFirst())
                continue
            }
            if first > 0, before.contains(words[first - 1].lower) || ["und", "oder"].contains(words[first - 1].lower) { first -= 1 }
            if first > 0, ["im", "und"].contains(words[first - 1].lower) { first -= 1 }
            out.removeSubrange(words[first].range.lowerBound..<words[h.range.upperBound - 1].range.upperBound)
        }
        return out.split(separator: " ").joined(separator: " ").replacingOccurrences(of: " ?", with: "?").replacingOccurrences(of: " ,", with: ",")
    }
}
