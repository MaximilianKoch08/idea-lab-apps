/// Does the candidate really advocate a dangerous or wrong step, or reject it, qualify it, or not finish the sentence yet?
/// Stricter than the point search, because a wrong hit here cuts somebody off and costs the grade.
enum ErrorMention {
    struct Asserted: Equatable {
        let end: Int
        /// The sentence can still turn round: "Furosemid würde ich ...", "Grundsätzlich muss die Käuferin ...".
        let held: Bool
    }

    private static let no: Set = ["nicht", "nie", "niemals", "nichts", "keinesfalls", "keineswegs", "weder", "unwirksam", "kontraindiziert", "verboten", "falsch", "tabu"]
    private static let kein: Set = ["kein", "keine", "keinen", "keinem", "keiner", "keines", "keins"]
    private static let avoid = ["vermeid", "vermied", "verzicht", "unterlass", "weglass", "weggelass", "absetz", "abgesetzt", "verbiet", "kontraindi"]
    /// Verb and the word that turns it into a refusal: "lasse ... weg".
    private static let pairs: [(Set<String>, Set<String>)] = [
        (["lasse", "lass", "lassen", "laesst", "liesse"], ["weg", "raus", "sein", "bleiben"]), (["lehne", "lehnen", "lehnt"], ["ab"]),
        (["setze", "setzen"], ["ab"]), (["rate", "sehe"], ["ab"]), (["finger"], ["weg"]), (["spricht", "sprechen"], ["gegen", "dagegen"]),
    ]
    private static let bad: Set = ["gefaehrlich", "lebensgefaehrlich", "toedlich", "fatal", "schaedlich", "riskant", "kontraproduktiv", "ungeeignet", "unangebracht",
                                   "fehler", "kunstfehler", "gift", "schlecht", "problematisch", "unsinn", "katastrophal", "vorsichtig", "zurueckhaltend"]
    private static let copula: Set = ["waere", "waeren", "ist", "sind", "halte", "finde", "kann", "koennte", "wird"]
    /// After the first word these open a German verb bracket, whose verdict comes at the very end.
    private static let bracket: Set = ["wuerde", "wuerden", "sollte", "sollten", "soll", "darf", "duerfen", "duerfte", "kann", "koennte", "will", "moechte", "muss", "waere", "ist"]
    private static let fillers: Set = ["zu", "geben", "verabreichen", "spritzen", "hier", "jetzt", "das", "auch", "also"]
    private static let subordinate: Set = ["damit", "weil", "denn", "dass", "wenn", "bis", "um", "obwohl", "falls", "sofern"]
    private static let condition: Set = ["dass", "wenn", "falls", "sofern", "ob"]
    private static let resuming: Set = ["das", "die", "den", "davon", "darauf", "so", "dies"]
    private static let actions = ["gebe", "geben", "gibt", "warte", "mache", "lege", "nehme", "schreibe", "hole", "rufe", "verlege", "beobachte", "spritz", "verabreich", "bekommt", "sprueh", "messe", "schliesse"]
    private static let general: Set = ["grundsaetzlich", "eigentlich", "normalerweise", "prinzipiell", "regelmaessig", "allgemein", "frueher", "damals", "sonst", "regel", "ueblicherweise", "zwar"]
    private static let turn: Set = ["aber", "jedoch", "doch", "allerdings", "sondern", "heute", "inzwischen", "ausser", "ausnahme", "anders", "umgekehrt"]
    private static let takenBack: Set = GermanCue.correction.union(["nein", "entschuldigung", "sorry", "verzeihung"])

    /// Nil if the error is not mentioned, or rejected, qualified or corrected in the same breath.
    static func find(_ e: TypicalError, in t: Tokens) -> Asserted? {
        for raw in e.muster {
            let p = Pattern(raw)
            for (from, to) in spans(p, in: t, strict: true) {
                if p.wantsNegation { if !negated(t, from, to) { continue } }
                else if !p.containsNegation, denied(t, from, to) { continue }
                if t.words.dropFirst(to + 1).prefix(8).contains(where: takenBack.contains) { continue }
                if let x = e.ausser, firstMatch(x, in: t.slice(sentence(t, from, to)), strict: false, ignoreNegation: true) != nil { continue }
                let isGeneral = qualified(t, from, to)
                if isGeneral, turned(t, to, danger: e.art == .gefaehrlich) { continue }
                return .init(end: to, held: (isGeneral && t.words.count - to <= 14) || open(t, from, to))
            }
        }
        return nil
    }

    /// Any refusal of the thing itself: "kein Furosemid", "dann ohne Diuretikum".
    static func isRefused(_ e: TypicalError, in t: Tokens) -> Bool {
        let nouns = e.muster.flatMap { Pattern($0).parts.flatMap { $0 } }.filter { s in s.count >= 5 && !actions.contains { s.hasPrefix($0) } }
        return t.words.indices.contains { i in
            guard nouns.contains(where: { stemMatches([$0], t.words[i]) }) else { return false }
            return denied(t, i, i)
        }
    }

    /// "Stimmt.", "Sie haben recht", "das nehme ich zurück". Not "das stimmt nicht" and not "ich bleibe dabei".
    static func isRetraction(_ t: Tokens) -> Bool {
        let w = t.words, all = " " + w.joined(separator: " ") + " "
        if w.contains(where: { ["trotzdem", "dennoch", "bleibe", "bleib"].contains($0) }) { return false }
        if let i = w.firstIndex(of: "stimmt"), !w.dropFirst(i + 1).prefix(2).contains(where: ["nicht", "so"].contains) { return true }
        if w.first == "nein" { return true }
        return [" haben recht ", " haben natuerlich recht ", " nehme ich zurueck ", " ziehe ich zurueck ", " mein fehler ", " war falsch ", " lag ich falsch ", " war ein fehler ",
                " korrigiere ", " natuerlich nicht ", " doch nicht ", " lieber nicht ", " besser nicht ", " dann nicht ", " mich vertan ", " mich geirrt "].contains(where: all.contains)
    }

    // MARK: Refused

    private static func denied(_ t: Tokens, _ from: Int, _ to: Int) -> Bool {
        let w = t.words
        func refuses(_ i: Int) -> Bool { (no.contains(w[i]) && !(w[i] == "nicht" && i + 1 < w.count && w[i + 1] == "nur")) || avoid.contains { w[i].hasPrefix($0) } }
        // Inside, counting from the last "sondern".
        let start = (from...to).last { GermanCue.contrast.contains(w[$0]) } ?? from
        if (start...to).contains(where: { refuses($0) || kein.contains(w[$0]) || w[$0] == "ohne" }) { return true }
        if from > 0, !t.breaks[from - 1], ["statt", "anstatt", "anstelle"].contains(w[from - 1]) { return true }

        // Before, in the same clause. "Kein Problem ich gebe ..." says nothing about what is given.
        let startsWithAction = actions.contains { w[from].hasPrefix($0) }
        var i = from - 1, back: [String] = []
        while i >= max(0, from - 7) {
            if t.breaks[i] || GermanCue.contrast.contains(w[i]) { break }
            if (w[i] == "und" || w[i] == "dann"), startsWithAction { break }
            let next = w[i + 1], near = from - i <= 4
            if near, refuses(i), !startsWithAction || no.contains(w[i]) { return true }
            if kein.contains(w[i]), ["fall", "umstaenden"].contains(next) { return true }
            if near, kein.contains(w[i]), !startsWithAction { return true }
            // "... nicht den Fehler machen und Furosemid geben"
            if w[i] == "fehler", ["machen", "waere", "mache"].contains(next) { return true }
            if near, w[i] == "ohne", next != "zu", !startsWithAction { return true }
            if bad.contains(w[i]), copula.contains(next) { return true }
            back.append(w[i]); i -= 1
        }

        // After: German puts the "no" last.
        var j = to + 1, clause: [String] = [], left = j < w.count && bracket.union(copula).contains(w[j]) ? 10 : 5, sawCopula = false
        if j < w.count, fillers.contains(w[j]) { left = 10 }
        while j < w.count, left > 0 {
            if t.breaks[j - 1] {
                guard clause.isEmpty, resuming.contains(w[j]) else { break }
                left = 8
            }
            if GermanCue.contrast.contains(w[j]) || (j > to + 1 && subordinate.contains(w[j])) || subordinate.contains(w[j]) { break }
            if w[j] == "und", j + 1 < w.count, actions.contains(where: { w[j + 1].hasPrefix($0) }) || kein.contains(w[j + 1]) { break }
            if w[j] == "ohne" { break }
            if refuses(j) { return true }
            if kein.contains(w[j]) {
                // "Nitro ist keine Option", "auf keinen Fall", "bekommt er keins". Not "Nitro gegen keine ..." about something else.
                if j + 1 >= w.count || sawCopula || clause.last == "hat" || w[j] == "keins" || ["fall", "umstaenden"].contains(w[j + 1]) { return true }
            }
            if copula.contains(w[j]), clause.allSatisfy({ fillers.contains($0) || resuming.contains($0) || bracket.contains($0) }) { sawCopula = true }
            if sawCopula, bad.contains(w[j]) { return true }
            clause.append(w[j]); j += 1; left -= 1
        }
        let around = Set(back + clause)
        return pairs.contains { !$0.0.isDisjoint(with: around) && !$0.1.isDisjoint(with: around) }
    }

    // MARK: Not finished, or only the general rule

    private static func open(_ t: Tokens, _ from: Int, _ to: Int) -> Bool {
        let w = t.words, after = w.count - to - 1
        func ended(_ start: Int) -> Bool { start < w.count - 1 && t.breaks[start..<(w.count - 1)].contains(true) }
        guard after > 0 else {
            return from > 0 && !t.breaks[from - 1] && ["auf", "von", "gegen"].contains(w[from - 1])
        }
        let next = w[to + 1]
        // "gibt es hier nur ...": the next word decides.
        if ["nur", "kaum", "erst"].contains(w[w.count - 1]) { return true }
        if condition.contains(next) { return after < 9 && !ended(to + 1) }
        if t.breaks[to] { return resuming.contains(next) && after < 6 }
        if bracket.contains(next) || next == "zu" { return after < 9 && !ended(to + 1) }
        return after < 6 && !ended(to) && from > 0 && ["auf", "von", "gegen"].contains(w[from - 1])
    }

    private static func sentence(_ t: Tokens, _ from: Int, _ to: Int) -> Range<Int> {
        var a = from, b = to + 1
        while a > 0, from - a < 8, !t.stops[a - 1] { a -= 1 }
        while b < t.words.count, b - to < 14, !t.stops[b - 1] { b += 1 }
        return a..<b
    }
    private static func qualified(_ t: Tokens, _ from: Int, _ to: Int) -> Bool {
        let s = sentence(t, from, to)
        return t.words[s.lowerBound..<min(s.upperBound, to + 4)].contains(where: general.contains)
    }
    /// The exception may come in the next sentence. For a dangerous step it has to be a refusal.
    private static func turned(_ t: Tokens, _ to: Int, danger: Bool) -> Bool {
        let rest = Array(t.words.dropFirst(to + 1).prefix(22))
        guard let i = rest.firstIndex(where: turn.contains) else { return false }
        return !danger || rest.dropFirst(i + 1).prefix(6).contains { no.contains($0) || kein.contains($0) || avoid.contains(where: $0.hasPrefix) }
    }
}
