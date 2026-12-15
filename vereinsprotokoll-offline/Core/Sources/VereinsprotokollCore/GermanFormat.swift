import Foundation

/// German dates and durations without depending on the device locale.
public enum GermanFormat {
    public static let berlin = TimeZone(identifier: "Europe/Berlin") ?? TimeZone(secondsFromGMT: 3600)!

    static let weekdays = ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"]
    static let months = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September",
                         "Oktober", "November", "Dezember"]

    static func calendar(_ tz: TimeZone) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        return cal
    }

    /// "13.03.2026"
    public static func shortDate(_ d: Date, timeZone: TimeZone = berlin) -> String {
        let c = calendar(timeZone).dateComponents([.day, .month, .year], from: d)
        return String(format: "%02d.%02d.%04d", c.day ?? 0, c.month ?? 0, c.year ?? 0)
    }

    /// "Freitag, 13. März 2026"
    public static func longDate(_ d: Date, timeZone: TimeZone = berlin) -> String {
        let c = calendar(timeZone).dateComponents([.day, .month, .year, .weekday], from: d)
        let wd = weekdays[((c.weekday ?? 1) - 1 + 7) % 7]
        let month = months[((c.month ?? 1) - 1 + 12) % 12]
        return "\(wd), \(c.day ?? 0). \(month) \(c.year ?? 0)"
    }

    /// "13. März 2026"
    public static func mediumDate(_ d: Date, timeZone: TimeZone = berlin) -> String {
        let c = calendar(timeZone).dateComponents([.day, .month, .year], from: d)
        return "\(c.day ?? 0). \(months[((c.month ?? 1) - 1 + 12) % 12]) \(c.year ?? 0)"
    }

    /// A date at noon in German time (safe against time zone shifts when only the day matters).
    public static func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        calendar(berlin).date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))
            ?? Date(timeIntervalSince1970: 0)
    }

    /// "4:07" for minutes and seconds, "1:12:37" once past an hour.
    public static func elapsed(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// "2 Std. 3 Min.", "48 Min."
    public static func duration(_ seconds: Double) -> String {
        let total = max(0, Int((seconds / 60).rounded()))
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m) Min." }
        return m == 0 ? "\(h) Std." : "\(h) Std. \(m) Min."
    }

    /// File-name safe text: umlauts written out, everything else reduced to letters, digits and dashes.
    public static func fileSafe(_ s: String) -> String {
        let map: [Character: String] = ["ä": "ae", "ö": "oe", "ü": "ue", "Ä": "Ae", "Ö": "Oe", "Ü": "Ue", "ß": "ss"]
        var out = ""
        for ch in s {
            if let r = map[ch] { out += r } else if ch.isASCII && (ch.isLetter || ch.isNumber) { out.append(ch) } else { out += "-" }
        }
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}
