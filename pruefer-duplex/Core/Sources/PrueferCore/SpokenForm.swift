import Foundation

/// Between ear, screen and voice. The cases are written with "§ 437 Nr. 1"; people say "Paragraf vierhundertsiebenunddreißig Nummer eins".
public enum SpokenForm {
    private static let units = ["ein": 1, "eins": 1, "eine": 1, "zwei": 2, "drei": 3, "vier": 4, "fuenf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9]
    private static let teens = ["zehn": 10, "elf": 11, "zwoelf": 12, "dreizehn": 13, "vierzehn": 14, "fuenfzehn": 15, "sechzehn": 16, "siebzehn": 17, "achtzehn": 18, "neunzehn": 19]
    private static let tens = ["zwanzig": 20, "dreissig": 30, "vierzig": 40, "fuenfzig": 50, "sechzig": 60, "siebzig": 70, "achtzig": 80, "neunzig": 90]

    /// "siebenunddreißig" -> 37. Nil if the word is not a whole number below 1000.
    static func number(_ raw: String) -> Int? {
        var w = foldGerman(raw), sum = 0
        if let r = w.range(of: "hundert") {
            let head = String(w[..<r.lowerBound])
            guard let h = head.isEmpty ? 1 : units[head] else { return nil }
            sum = h * 100
            w = String(w[r.upperBound...])
            if w.isEmpty { return sum }
            if w.hasPrefix("und"), units[String(w.dropFirst(3))] != nil { w = String(w.dropFirst(3)) }
        }
        if let n = units[w] ?? teens[w] ?? tens[w] { return sum + n }
        if let r = w.range(of: "und"), let u = units[String(w[..<r.lowerBound])], let t = tens[String(w[r.upperBound...])] { return sum + t + u }
        return nil
    }

    /// What a speech recogniser wrote, in the form the case files expect: number words from 13 up (and any after
    /// "Paragraf", "Nummer" and so on) become digits, "Nummer" becomes "Nr", spelled letters are joined ("A S S", "V 4 R").
    public static func forMatching(_ text: String) -> String {
        let cues: Set = ["paragraf", "paragrafen", "paragraph", "paragraphen", "nummer", "nr", "absatz", "abs", "satz", "artikel", "§", "§§"]
        var out: [String] = [], previous = "", lastWasCitedNumber = false
        for part in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            let core = part.trimmingCharacters(in: .punctuationCharacters), key = foldGerman(core)
            let tail = part.hasSuffix(core) ? "" : String(part[part.range(of: core)!.upperBound...])
            let cued = cues.contains(previous) || (previous == "und" && lastWasCitedNumber)
            var word = part, isNumber = false
            if !key.isEmpty, let n = number(core), n >= 13 || (cued && n > 0) { word = String(n) + tail; isNumber = true }
            else if key == "nummer" { word = "Nr" }
            if key != "und" { lastWasCitedNumber = (isNumber || key.first?.isNumber == true) && (cued || lastWasCitedNumber) }
            previous = key.isEmpty ? part : key
            out.append(word)
        }
        return joinSpelled(out).joined(separator: " ")
    }

    private static func joinSpelled(_ words: [String]) -> [String] {
        var out: [String] = [], run: [String] = []
        func flush() {
            let letters = run.filter { $0.first?.isLetter == true }.count
            if letters >= 2 { out.append(run.map { $0.lowercased() == "vier" ? "4" : $0 }.joined()) } else { out += run }
            run = []
        }
        for w in words {
            let single = w.count == 1 && (w.first!.isLetter || (w.first!.isNumber && !run.isEmpty))
            let spelledFour = w.lowercased() == "vier" && run.last?.lowercased() == "v"
            if single || spelledFour { run.append(w) } else { flush(); out.append(w) }
        }
        flush()
        return out
    }

    /// How the examiner says a line: a speech voice reads "§ 437 Nr. 1 BGB" badly.
    public static func forVoice(_ text: String) -> String {
        var t = text
        for (from, to) in [("§§", "Paragrafen"), ("§", "Paragraf"), ("Nr.", "Nummer"), ("Abs.", "Absatz"), ("i.v.", "intravenös"), ("SpO2", "Sauerstoffsättigung"),
                           ("mmHg", "Millimeter Quecksilber"), ("/min", " pro Minute"), ("BGB", "B G B"), ("EKG", "E K G"), ("PCI", "P C I"), ("„", ""), ("“", "")] {
            t = t.replacingOccurrences(of: from, with: to)
        }
        return t
    }
}

/// Wraps another understanding so that it sees "437 Nr 1" where the recogniser wrote number words.
public struct SpokenUnderstanding: Sendable {
    public init() {}
    public func analyze(question: Question, text: String) -> Analysis {
        KeywordUnderstanding().analyzeNow(question: question, text: SpokenForm.forMatching(text))
    }
}
