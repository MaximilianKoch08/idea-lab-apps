import Foundation

/// Splits spoken German into sentences without breaking at "e. V.", "z. B.", "Nr. 3" or "am 13. März".
public enum SentenceSplitter {
    static let abbreviations: Set<String> = [
        "e.v", "v", "z.b", "b", "nr", "bzw", "ca", "dr", "str", "abs", "vgl", "u.a", "d.h", "h", "evtl", "ggf",
        "inkl", "zzgl", "max", "min", "geb", "hr", "fr", "tel", "s", "bsp", "jan", "feb", "mrz", "apr", "aug", "sep",
        "sept", "okt", "nov", "dez", "st", "prof", "mio", "tsd", "e", "u", "z", "d",
    ]

    public static func split(_ text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        let chars = Array(text)
        var i = 0
        func flush() {
            let s = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { sentences.append(s) }
            current = ""
        }
        while i < chars.count {
            let ch = chars[i]
            if ch == "\n" {
                flush()
                i += 1
                continue
            }
            current.append(ch)
            if ch == "." || ch == "!" || ch == "?" {
                // Swallow runs like "?!" or "...".
                while i + 1 < chars.count, ".!?".contains(chars[i + 1]) {
                    i += 1
                    current.append(chars[i])
                }
                let atEnd = i + 1 >= chars.count
                let nextIsSpace = !atEnd && chars[i + 1].isWhitespace
                if atEnd || nextIsSpace {
                    if ch == "." && !isSentenceEnd(current, following: chars, after: i) {
                        i += 1
                        continue
                    }
                    flush()
                }
            }
            i += 1
        }
        flush()
        return sentences
    }

    /// Decides whether a period ends the sentence.
    static func isSentenceEnd(_ current: String, following chars: [Character], after index: Int) -> Bool {
        let trimmed = current.dropLast().trimmingCharacters(in: .whitespaces)
        let lastToken = trimmed.split(whereSeparator: { $0 == " " }).last.map(String.init) ?? ""
        let token = lastToken.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "(\"„“"))
        if abbreviations.contains(token) { return false }
        // Ordinal numbers like "13. März" or "1. Vorsitzender": a number followed by a lowercase word or a month.
        if !token.isEmpty, token.allSatisfy(\.isNumber), token.count <= 2 {
            var j = index + 1
            while j < chars.count, chars[j].isWhitespace { j += 1 }
            if j < chars.count {
                let rest = String(chars[j..<min(chars.count, j + 12)])
                if chars[j].isLowercase || GermanFormat.months.contains(where: { rest.hasPrefix($0) }) { return false }
            }
        }
        return true
    }
}

/// German number words from null to neunundneunzig, plus the article forms of "eins" ("einer Enthaltung").
public enum GermanNumbers {
    static let units = ["", "ein", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun"]
    static let tens = ["", "zehn", "zwanzig", "dreißig", "vierzig", "fünfzig", "sechzig", "siebzig", "achtzig", "neunzig"]
    static let teens = ["zehn", "elf", "zwölf", "dreizehn", "vierzehn", "fünfzehn", "sechzehn", "siebzehn",
                        "achtzehn", "neunzehn"]

    /// Every spelled-out form mapped to its value.
    public static let words: [String: Int] = {
        var w: [String: Int] = [
            "null": 0, "keine": 0, "keiner": 0, "kein": 0, "niemand": 0,
            "eins": 1, "ein": 1, "eine": 1, "einer": 1, "einem": 1, "einen": 1, "zwo": 2,
            "dreissig": 30, "hundert": 100, "einhundert": 100,
        ]
        for n in 2...9 { w[units[n]] = n }
        for (i, t) in teens.enumerated() { w[t] = 10 + i }
        for t in 2...9 {
            w[tens[t]] = t * 10
            for u in 1...9 {
                w[units[u] + "und" + tens[t]] = t * 10 + u
                if t == 3 { w[units[u] + "unddreissig"] = 30 + u }
            }
        }
        return w
    }()

    /// Regex alternation for a number token, longest words first so "einer" wins over "ein".
    public static let pattern: String = {
        let alts = words.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
        return "(?:\\d{1,3}|" + alts.joined(separator: "|") + ")"
    }()

    /// "17" → 17, "siebzehn" → 17, "einer" → 1, "keine" → 0.
    public static func value(of token: String) -> Int? {
        let t = token.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let v = Int(t) { return v }
        return words[t]
    }
}

/// Small helpers around NSRegularExpression (works the same on Linux and iOS).
enum Rx {
    static func make(_ pattern: String, caseInsensitive: Bool = true) -> NSRegularExpression {
        // Patterns are constants in this file; a typo should fail loudly in the tests.
        try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    static func matches(_ rx: NSRegularExpression, in s: String) -> [NSTextCheckingResult] {
        rx.matches(in: s, range: NSRange(s.startIndex..., in: s))
    }

    static func first(_ rx: NSRegularExpression, in s: String) -> NSTextCheckingResult? {
        rx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s))
    }

    static func contains(_ rx: NSRegularExpression, _ s: String) -> Bool { first(rx, in: s) != nil }

    static func group(_ m: NSTextCheckingResult, _ i: Int, in s: String) -> String? {
        guard i < m.numberOfRanges, let r = Range(m.range(at: i), in: s) else { return nil }
        return String(s[r])
    }
}
