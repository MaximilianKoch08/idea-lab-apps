import Foundation

/// One VEVENT/VTODO from an iCalendar file (Moodle "Kalender exportieren", WebUntis iCal, school calendars).
public struct CalendarEvent: Equatable, Sendable {
    public var uid: String?
    public var summary: String
    public var description: String
    public var categories: [String]
    public var start: Date
    public var allDay: Bool
    /// DTEND, or DTSTART + DURATION. nil when the event has neither.
    public var end: Date? = nil
    /// True when the event carries an RRULE (a series, e.g. a weekly lesson).
    public var recurring: Bool = false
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
        var end: Date? = nil
        if p["DTSTART"] != nil {
            if let e = p["DTEND"], let (d, _) = parseDate(e.value, params: e.params, defaultTZ: tz) {
                end = d
            } else if let dur = p["DURATION"].flatMap({ parseDuration($0.value) }) {
                end = date.addingTimeInterval(dur)
            }
        }
        return CalendarEvent(uid: p["UID"]?.value, summary: summary,
                             description: unescape(p["DESCRIPTION"]?.value ?? ""),
                             categories: cats, start: date, allDay: allDay, end: end,
                             recurring: (p["RRULE"]?.value.uppercased().contains("FREQ=") ?? false))
    }

    /// "PT45M", "PT1H30M", "P1D" → seconds.
    static func parseDuration(_ value: String) -> TimeInterval? {
        var total: TimeInterval = 0
        var number = ""
        var sawUnit = false
        for ch in value.uppercased() {
            if ch.isNumber { number.append(ch); continue }
            let n = TimeInterval(Int(number) ?? 0)
            switch ch {
            case "W": total += n * 7 * 86400
            case "D": total += n * 86400
            case "H": total += n * 3600
            case "M": total += n * 60
            case "S": total += n
            case "P", "T", "+": number = ""; continue
            default: return nil
            }
            number = ""
            sawUnit = true
        }
        return sawUnit ? total : nil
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
        /// Timetable lessons (WebUntis) left out: they are not deadlines.
        public var skippedLessons: Int = 0
        /// Earlier imports that are no longer in the calendar (cancelled or moved away), removed.
        public var removed: Int = 0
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

    /// The subject whose keyword appears as a whole word in the event's categories or title; the description only
    /// as a last resort, without links and without 2-letter codes (a link or "MA" in a long text says little).
    public func match(_ e: CalendarEvent, subjects: [Subject]) -> Subject? {
        let description = e.description
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.contains("://") && !$0.lowercased().hasPrefix("www.") }
            .joined(separator: " ")
        let haystacks = [(e.categories.joined(separator: " "), 2), (e.summary, 2), (description, 3)]
        for (text, minLength) in haystacks {
            let hay = text.lowercased()
            let words = Set(hay.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
            var best: (Subject, Int)? = nil
            for s in subjects {
                for k in CalendarImporter.keywords(for: s) where k.count >= minLength {
                    let hit = k.contains(" ") ? hay.contains(k) : words.contains(k)
                    if hit, k.count > (best?.1 ?? 0) { best = (s, k.count) }
                }
            }
            if let b = best { return b.0 }
        }
        return nil
    }

    /// Timetable lessons: a series (RRULE), or a title that comes back on the same weekday and time in another week,
    /// lasting at most 100 minutes, whose title names no kind of deadline. WebUntis feeds are mostly these.
    public func lessons(in events: [CalendarEvent], calendar: Calendar = Schedule.germanCalendar()) -> Set<Int> {
        func isCandidate(_ e: CalendarEvent) -> Bool {
            guard !e.allDay, let end = e.end, end.timeIntervalSince(e.start) <= 100 * 60 else { return false }
            return DeadlineKind.guess(from: e.summary + " " + e.categories.joined(separator: " ")) == .sonstiges
        }
        var slots: [String: [Int]] = [:]
        var out = Set<Int>()
        for (i, e) in events.enumerated() where isCandidate(e) {
            if e.recurring { out.insert(i); continue }
            let c = calendar.dateComponents([.weekday, .hour, .minute], from: e.start)
            let key = "\(e.summary.lowercased())|\(c.weekday ?? 0)|\(c.hour ?? 0)|\(c.minute ?? 0)"
            slots[key, default: []].append(i)
        }
        for (_, idx) in slots {
            let days = Set(idx.map { calendar.startOfDay(for: events[$0].start) })
            if days.count >= 2 { out.formUnion(idx) }
        }
        return out
    }

    /// Merges `events` into `deadlines`. Past events (before the start of today) and timetable lessons are skipped.
    /// With `removeMissing` (the whole feed from the saved link), future, open calendar deadlines whose UID is no
    /// longer in the feed are removed.
    public func merge(_ events: [CalendarEvent], into deadlines: inout [Deadline], subjects: [Subject],
                      now: Date, calendar: Calendar = Schedule.germanCalendar(), removeMissing: Bool = false) -> Result {
        var r = Result(added: 0, updated: 0, skippedPast: 0, unmatched: 0)
        let today = calendar.startOfDay(for: now)
        let lessonIndices = lessons(in: events, calendar: calendar)
        if removeMissing {
            let keptUIDs = Set(events.enumerated().filter { !lessonIndices.contains($0.offset) }.compactMap { $0.element.uid })
            let before = deadlines.count
            deadlines.removeAll {
                $0.source == .calendar && !$0.done && $0.due >= today
                    && $0.externalID.map { !keptUIDs.contains($0) } ?? false
            }
            r.removed = before - deadlines.count
        }
        for (index, e) in events.enumerated() {
            if e.start < today { r.skippedPast += 1; continue }
            if lessonIndices.contains(index) { r.skippedLessons += 1; continue }
            let subject = match(e, subjects: subjects)
            let kind = DeadlineKind.guess(from: e.summary + " " + e.categories.joined(separator: " "))
            let existing: Int?
            if let uid = e.uid {
                existing = deadlines.firstIndex { $0.externalID == uid }
            } else {
                existing = deadlines.firstIndex { $0.source == .calendar && $0.externalID == nil && $0.title == e.summary && $0.due == e.start }
            }
            if let i = existing {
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
