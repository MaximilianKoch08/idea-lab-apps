import Foundation

/// One VEVENT/VTODO from an iCalendar file (Moodle "Kalender exportieren", WebUntis iCal, school calendars).
public struct CalendarEvent: Equatable, Sendable {
    public var uid: String?
    public var summary: String
    public var description: String
    public var categories: [String]
    public var start: Date
    public var allDay: Bool
}

/// A small, forgiving iCalendar reader: line unfolding, escaped text, UTC, TZID and date-only values.
public enum ICSParser {
    public static func parse(_ text: String, defaultTimeZone: TimeZone = TimeZone(identifier: "Europe/Berlin")!) -> [CalendarEvent] {
        // Unfold: a line starting with space or tab continues the previous one.
        var lines: [String] = []
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n") {
            if let first = raw.first, (first == " " || first == "\t"), !lines.isEmpty {
                lines[lines.count - 1] += String(raw.dropFirst())
            } else {
                lines.append(raw)
            }
        }

        var events: [CalendarEvent] = []
        var current: [String: (params: [String: String], value: String)]? = nil
        for line in lines {
            let upper = line.uppercased()
            if upper == "BEGIN:VEVENT" || upper == "BEGIN:VTODO" { current = [:]; continue }
            if upper == "END:VEVENT" || upper == "END:VTODO" {
                if let c = current, let e = makeEvent(c, tz: defaultTimeZone) { events.append(e) }
                current = nil
                continue
            }
            guard current != nil, let colon = firstUnquotedColon(line) else { continue }
            let head = String(line[..<colon])
            let value = String(line[line.index(after: colon)...])
            var parts = head.components(separatedBy: ";")
            let name = parts.removeFirst().uppercased()
            var params: [String: String] = [:]
            for p in parts {
                let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 { params[kv[0].uppercased()] = kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            }
            if current?[name] == nil { current?[name] = (params, value) }
        }
        return events
    }

    private static func firstUnquotedColon(_ s: String) -> String.Index? {
        var quoted = false
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            if ch == "\"" { quoted.toggle() }
            if ch == ":" && !quoted { return i }
            i = s.index(after: i)
        }
        return nil
    }

    private static func makeEvent(_ p: [String: (params: [String: String], value: String)], tz: TimeZone) -> CalendarEvent? {
        guard let dateProp = p["DTSTART"] ?? p["DUE"] ?? p["DTEND"],
              let (date, allDay) = parseDate(dateProp.value, params: dateProp.params, defaultTZ: tz) else { return nil }
        let summary = unescape(p["SUMMARY"]?.value ?? "").trimmingCharacters(in: .whitespaces)
        guard !summary.isEmpty else { return nil }
        let cats = (p["CATEGORIES"]?.value).map { unescape($0).components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } } ?? []
        return CalendarEvent(uid: p["UID"]?.value, summary: summary,
                             description: unescape(p["DESCRIPTION"]?.value ?? ""),
                             categories: cats, start: date, allDay: allDay)
    }

    static func parseDate(_ value: String, params: [String: String], defaultTZ: TimeZone) -> (Date, Bool)? {
        let v = value.trimmingCharacters(in: .whitespaces)
        let digits = v.filter { $0.isNumber }
        var cal = Calendar(identifier: .gregorian)
        let isDateOnly = params["VALUE"]?.uppercased() == "DATE" || (v.count == 8 && digits.count == 8)
        if v.hasSuffix("Z") {
            cal.timeZone = TimeZone(identifier: "UTC")!
        } else if let tzid = params["TZID"], let tz = TimeZone(identifier: tzid) {
            cal.timeZone = tz
        } else {
            cal.timeZone = defaultTZ
        }
        guard digits.count >= 8 else { return nil }
        let chars = Array(digits)
        func num(_ a: Int, _ len: Int) -> Int? { a + len <= chars.count ? Int(String(chars[a..<a + len])) : nil }
        var comps = DateComponents()
        comps.year = num(0, 4); comps.month = num(4, 2); comps.day = num(6, 2)
        if isDateOnly {
            // All-day: keep the calendar day in the student's own time zone.
            cal.timeZone = defaultTZ
            comps.hour = 0; comps.minute = 0
        } else {
            comps.hour = num(8, 2) ?? 0; comps.minute = num(10, 2) ?? 0; comps.second = num(12, 2) ?? 0
        }
        guard let d = cal.date(from: comps) else { return nil }
        return (d, isDateOnly)
    }

    static func unescape(_ s: String) -> String {
        var out = ""
        var it = s.makeIterator()
        while let c = it.next() {
            if c == "\\", let n = it.next() {
                switch n {
                case "n", "N": out.append("\n")
                default: out.append(n)
                }
            } else {
                out.append(c)
            }
        }
        return out
    }
}

/// Turns calendar events into deadlines, matches them to subjects and updates earlier imports instead of duplicating them.
public struct CalendarImporter: Sendable {
    public struct Result: Equatable, Sendable {
        public var added: Int
        public var updated: Int
        public var skippedPast: Int
        public var unmatched: Int
    }

    public init() {}

    /// Lower-cased words that point to a subject: name, short code, aliases, plus common German long forms.
    static func keywords(for s: Subject) -> [String] {
        var k = [s.name.lowercased(), s.short.lowercased()] + s.aliases.map { $0.lowercased() }
        let first = s.name.lowercased().components(separatedBy: " ").first ?? ""
        k.append(first)
        let longForms: [String: [String]] = [
            "mathe": ["mathematik", "math"], "deutsch": ["german"], "englisch": ["english"],
            "bio": ["biologie", "biology"], "biologie": ["bio"], "chemie": ["chem"], "physik": ["phy", "physics"],
            "geschichte": ["ges", "history"], "informatik": ["inf", "info"], "erdkunde": ["geographie", "ek"],
            "politik": ["powi", "sowi"], "französisch": ["franz", "frz"], "spanisch": ["span"], "latein": ["lat"],
            "kunst": ["ku"], "musik": ["mu"], "sport": ["spo"], "religion": ["reli", "ethik"],
        ]
        k += longForms[first] ?? []
        return Array(Set(k.filter { $0.count >= 2 }))
    }

    /// The subject whose keyword appears as a whole word in the event's categories, title or description.
    public func match(_ e: CalendarEvent, subjects: [Subject]) -> Subject? {
        let haystacks = [e.categories.joined(separator: " "), e.summary, e.description].map { $0.lowercased() }
        for hay in haystacks {
            let words = Set(hay.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
            var best: (Subject, Int)? = nil
            for s in subjects {
                for k in CalendarImporter.keywords(for: s) {
                    let hit = k.contains(" ") ? hay.contains(k) : words.contains(k)
                    if hit, k.count > (best?.1 ?? 0) { best = (s, k.count) }
                }
            }
            if let b = best { return b.0 }
        }
        return nil
    }

    /// Merges `events` into `deadlines`. Past events (before the start of today) are skipped.
    public func merge(_ events: [CalendarEvent], into deadlines: inout [Deadline], subjects: [Subject],
                      now: Date, calendar: Calendar = Schedule.germanCalendar()) -> Result {
        var r = Result(added: 0, updated: 0, skippedPast: 0, unmatched: 0)
        let today = calendar.startOfDay(for: now)
        for e in events {
            if e.start < today { r.skippedPast += 1; continue }
            let subject = match(e, subjects: subjects)
            let kind = DeadlineKind.guess(from: e.summary + " " + e.categories.joined(separator: " "))
            if let uid = e.uid, let i = deadlines.firstIndex(where: { $0.externalID == uid }) {
                var d = deadlines[i]
                let changed = d.title != e.summary || d.due != e.start
                d.title = e.summary
                d.due = e.start
                d.allDay = e.allDay
                if d.subjectID == nil { d.subjectID = subject?.id }
                if d.subjectID == nil && !d.done { r.unmatched += 1 }
                deadlines[i] = d
                if changed { r.updated += 1 }
            } else {
                deadlines.append(Deadline(subjectID: subject?.id, title: e.summary, kind: kind, due: e.start,
                                          allDay: e.allDay, source: .calendar, externalID: e.uid, addedAt: now))
                r.added += 1
                if subject == nil { r.unmatched += 1 }
            }
        }
        return r
    }
}
