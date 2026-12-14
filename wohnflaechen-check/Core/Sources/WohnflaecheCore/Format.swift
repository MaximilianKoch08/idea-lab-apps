import Foundation

/// German number formatting without depending on the device locale ("71,34 m²", "−12,3 %").
public enum Format {
    public static let minus = "\u{2212}"

    /// Rounds half away from zero to `decimals` places.
    public static func round(_ v: Double, _ decimals: Int = 2) -> Double {
        let f = pow(10, Double(decimals))
        // The tiny nudge keeps values like 1.125 (stored as 1.12499999…) rounding up, as on paper.
        let nudged = v + (v >= 0 ? 1e-9 : -1e-9)
        return (nudged * f).rounded(.toNearestOrAwayFromZero) / f
    }

    public static func number(_ v: Double, decimals: Int = 2) -> String {
        let r = round(v, decimals)
        let negative = r < 0
        var s = String(format: "%.\(decimals)f", abs(r))
        var intPart = s
        var fracPart = ""
        if let dot = s.firstIndex(of: ".") {
            intPart = String(s[..<dot])
            fracPart = String(s[s.index(after: dot)...])
        }
        // Thousands separator.
        var grouped = ""
        for (i, ch) in intPart.reversed().enumerated() {
            if i > 0 && i % 3 == 0 { grouped.append(".") }
            grouped.append(ch)
        }
        s = String(grouped.reversed())
        if !fracPart.isEmpty { s += "," + fracPart }
        return (negative ? minus : "") + s
    }

    public static func area(_ v: Double) -> String { number(v) + " m²" }

    /// "+1,20 m²" / "−1,20 m²" / "0,00 m²".
    public static func signedArea(_ v: Double) -> String {
        let r = round(v)
        return (r > 0 ? "+" : "") + area(r)
    }

    public static func length(_ v: Double) -> String { number(v) + " m" }

    /// "63,54 €"; with `decimals: 0` "2.287 €".
    public static func euro(_ v: Double, decimals: Int = 2) -> String { number(v, decimals: decimals) + " €" }

    public static func percent(_ v: Double, decimals: Int = 1) -> String { number(v, decimals: decimals) + " %" }

    public static func signedPercent(_ v: Double, decimals: Int = 1) -> String {
        let r = round(v, decimals)
        return (r > 0 ? "+" : "") + percent(r, decimals: decimals)
    }

    /// Whole-number share like "100 %", "50 %", "84 %".
    public static func share(_ v: Double) -> String { number(v * 100, decimals: 0) + " %" }

    /// Reads "78", "78,5", "78.5", " 4,80 m " and "1.234,5". Nil for anything else.
    public static func parse(_ text: String) -> Double? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["m²", "qm", "m2", "m"] where s.lowercased().hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        guard !s.isEmpty else { return nil }
        if s.contains(",") {
            s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        }
        guard let v = Double(s), v.isFinite else { return nil }
        return v
    }

    /// "12.12.2026" in German time.
    public static func date(_ d: Date, timeZone: TimeZone = TimeZone(identifier: "Europe/Berlin") ?? .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.day, .month, .year], from: d)
        return String(format: "%02d.%02d.%04d", c.day ?? 0, c.month ?? 0, c.year ?? 0)
    }
}
