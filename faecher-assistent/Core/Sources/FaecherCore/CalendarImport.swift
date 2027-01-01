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
    /// The RRULE itself ("FREQ=WEEKLY;BYDAY=MO"), and the starts it leaves out (EXDATE).
    public var rule: String? = nil
    public var exceptions: [Date] = []
    /// This event replaces the one of its series that would start then (RECURRENCE-ID).
    public var replaces: Date? = nil
    /// The room.
    public var location: String = ""
    public var isCancelled: Bool = false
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
        var exceptions: [Date] = []
        // An alarm inside an event has a description and a duration of its own.
        var inside: String?
        for line in lines {
            let upper = line.uppercased()
            if let part = inside {
                if upper == "END:" + part { inside = nil }
                continue
            }
            if upper == "BEGIN:VEVENT" || upper == "BEGIN:VTODO" { (current, exceptions) = ([:], []); continue }
            if upper == "END:VEVENT" || upper == "END:VTODO" {
                if let c = current, var e = makeEvent(c, tz: defaultTimeZone) {
                    e.exceptions = exceptions
                    events.append(e)
                }
                current = nil
                continue
            }
            if current != nil, upper.hasPrefix("BEGIN:") { inside = String(upper.dropFirst(6)); continue }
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
            if name == "EXDATE" {
                exceptions += value.components(separatedBy: ",").compactMap { parseDate($0, params: params, defaultTZ: defaultTimeZone)?.0 }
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
                             recurring: (p["RRULE"]?.value.uppercased().contains("FREQ=") ?? false), rule: p["RRULE"]?.value.uppercased(),
                             replaces: p["RECURRENCE-ID"].flatMap { parseDate($0.value, params: $0.params, defaultTZ: tz)?.0 },
                             location: unescape(p["LOCATION"]?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                             isCancelled: p["STATUS"]?.value.trimmingCharacters(in: .whitespaces).uppercased() == "CANCELLED")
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
            let tokens = CalendarImporter.tokens(hay)
            for s in subjects {
                for k in CalendarImporter.keywords(for: s) where k.count >= minLength {
                    // A plain word must be a whole word. A keyword with spaces or punctuation ("mathe lk",
                    // "q1-m-lk-alb", a remembered course name) must appear as the same run of words.
                    let parts = CalendarImporter.tokens(k)
                    if parts.joined().count < minLength { continue }
                    let hit = parts.count == 1 ? words.contains(parts[0]) : CalendarImporter.containsRun(tokens, parts)
                    if hit, k.count > (best?.1 ?? 0) { best = (s, k.count) }
                }
            }
            if let b = best { return b.0 }
        }
        return nil
    }

    static func tokens(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    static func containsRun(_ hay: [String], _ run: [String]) -> Bool {
        guard !run.isEmpty, run.count <= hay.count else { return false }
        for start in 0...(hay.count - run.count) where Array(hay[start..<start + run.count]) == run { return true }
        return false
    }

    /// The course an event is filed under: Moodle puts the course short name into CATEGORIES (the first one
    /// counts; commas would break the alias list). nil when absent.
    public static func course(of e: CalendarEvent) -> String? {
        e.categories.lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
    }

    /// Timetable lessons: a series (RRULE), or a title that comes back on the same weekday and time in another week,
    /// at most five hours long (a lab course), whose title names no kind of deadline. WebUntis feeds are mostly these.
    /// A lesson moved to another time once has the name of one of them.
    public func lessons(in events: [CalendarEvent], calendar: Calendar = Schedule.germanCalendar()) -> Set<Int> {
        func isCandidate(_ e: CalendarEvent) -> Bool {
            guard !e.allDay, let end = e.end, (600...18_000).contains(end.timeIntervalSince(e.start)) else { return false }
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
        let names = Set(out.map { events[$0].summary.lowercased() })
        for (i, e) in events.enumerated() where !out.contains(i) && names.contains(e.summary.lowercased()) && isCandidate(e) { out.insert(i) }
        return out
    }

    /// Merges `events` into `deadlines`. Past events (before the start of today) and timetable lessons are skipped.
    /// With `removeMissing` (the whole feed from the saved link), future, open calendar deadlines whose UID is no
    /// longer in the feed are removed, but only what came from this `feed`.
    public func merge(_ events: [CalendarEvent], into deadlines: inout [Deadline], subjects: [Subject],
                      now: Date, calendar: Calendar = Schedule.germanCalendar(), removeMissing: Bool = false, feed: CalendarFeed = .first) -> Result {
        var r = Result(added: 0, updated: 0, skippedPast: 0, unmatched: 0)
        let today = calendar.startOfDay(for: now)
        let lessonIndices = lessons(in: events, calendar: calendar)
        if removeMissing {
            let keptUIDs = Set(events.enumerated().filter { !lessonIndices.contains($0.offset) }.compactMap { $0.element.uid })
            let before = deadlines.count
            deadlines.removeAll {
                $0.source == .calendar && !$0.done && $0.due >= today && ($0.feed ?? .first) == feed
                    && $0.externalID.map { !keptUIDs.contains($0) } ?? false
            }
            r.removed = before - deadlines.count
        }
        for (index, e) in events.enumerated() {
            if lessonIndices.contains(index) { r.skippedLessons += 1; continue }
            if e.start < today { r.skippedPast += 1; continue }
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
                d.end = Self.end(of: e)
                d.feed = feed == .first ? nil : feed
                if let c = CalendarImporter.course(of: e) { d.course = c }
                if d.subjectID == nil { d.subjectID = subject?.id }
                if d.subjectID == nil && !d.done { r.unmatched += 1 }
                deadlines[i] = d
                if changed { r.updated += 1 }
            } else {
                deadlines.append(Deadline(subjectID: subject?.id, title: e.summary, kind: kind, due: e.start,
                                          allDay: e.allDay, source: .calendar, externalID: e.uid, addedAt: now,
                                          course: CalendarImporter.course(of: e), end: Self.end(of: e), feed: feed == .first ? nil : feed))
                r.added += 1
                if subject == nil { r.unmatched += 1 }
            }
        }
        return r
    }
}

extension CalendarImporter {
    /// The end of an exam or an appointment the same day. Moodle's deadlines end when they start.
    static func end(of e: CalendarEvent) -> Date? {
        guard !e.allDay, let end = e.end, (300...86_400).contains(end.timeIntervalSince(e.start)) else { return nil }
        return end
    }
}

extension AppData {
    /// Words that name no course: school-wide notices, year groups, course levels. Never learned as an alias.
    static let courseStopWords: Set<String> = [
        "erinnerung", "info", "infos", "information", "hinweis", "wichtig", "achtung", "neu", "neues", "vertretung",
        "entfall", "entfällt", "ausfall", "termin", "termine", "schule", "schulleitung", "sekretariat", "allgemein",
        "aktuell", "e1", "e2", "ef", "q1", "q2", "q3", "q4", "q11", "q12", "q21", "q22", "j1", "j2", "lk", "gk",
        "jahrgang", "jgst", "stufe", "oberstufe", "klasse", "kurs", "alle", "abi", "abitur",
    ]

    /// True when the name could be a specific course: at least 3 characters, not a stop word, not a year group
    /// ("Jahrgang 11", "Stufe Q1"), and not made only of stop words and numbers ("Q1-LK").
    static func isCourseLike(_ name: String) -> Bool {
        let lower = name.lowercased().trimmingCharacters(in: .whitespaces)
        guard lower.count >= 3, !courseStopWords.contains(lower),
              !lower.hasPrefix("jahrgang"), !lower.hasPrefix("stufe") else { return false }
        let tokens = CalendarImporter.tokens(lower)
        return tokens.contains { !courseStopWords.contains($0) && !$0.allSatisfy(\.isNumber) }
    }

    /// The name to remember for an imported deadline that matched no subject: its course (Moodle category), or
    /// else a course code in front of the title ("M-LK1: Abgabe Blatt 5" → "M-LK1"; it needs a digit or a hyphen,
    /// so "Erinnerung: …" or "Info: …" never count). nil when nothing would identify the course again.
    public static func courseHint(for d: Deadline) -> String? {
        guard d.source == .calendar else { return nil }
        if let c = d.course?.trimmingCharacters(in: .whitespaces), !c.isEmpty {
            return c.count <= 40 && !c.contains(",") && isCourseLike(c) ? c : nil
        }
        for separator in [":", " – ", " - "] {
            guard let r = d.title.range(of: separator) else { continue }
            let head = d.title[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            // A code, not a sentence: short, one word, a letter and a digit or hyphen, no kind of deadline.
            if (3...20).contains(head.count), !head.contains(" "), head.contains(where: \.isLetter),
               head.contains(where: { $0.isNumber || $0 == "-" }), isCourseLike(head),
               DeadlineKind.guess(from: head) == .sonstiges {
                return head
            }
            return nil
        }
        return nil
    }

    /// Indices of other open imports without a subject that remembering `hint` would assign as well.
    func sameCourseIndices(as index: Int, hint: String) -> [Int] {
        let run = CalendarImporter.tokens(hint)
        return deadlines.indices.filter { j in
            guard j != index, deadlines[j].subjectID == nil, !deadlines[j].done, deadlines[j].source == .calendar else { return false }
            let sameCourse = AppData.courseHint(for: deadlines[j]).map { $0.caseInsensitiveCompare(hint) == .orderedSame } ?? false
            return sameCourse || CalendarImporter.containsRun(CalendarImporter.tokens(deadlines[j].title), run)
        }
    }

    /// How many other open imports "Für künftige Importe merken" would also assign for this deadline.
    public func alsoAssignedCount(for deadlineID: UUID) -> Int {
        guard let i = deadlines.firstIndex(where: { $0.id == deadlineID }), let hint = AppData.courseHint(for: deadlines[i]) else { return 0 }
        return sameCourseIndices(as: i, hint: hint).count
    }

    /// Assigns a deadline to a subject. With `rememberCourse`, the deadline's course name (see `courseHint`)
    /// becomes an alias of the subject, so future imports match it, and other open imports without a subject
    /// from the same course are assigned right away. Returns how many other deadlines were assigned too.
    ///
    /// Undo: when a deadline whose choice added an alias is assigned again (another subject or none), that alias
    /// is removed from the earlier subject and the deadlines it pulled along go back to "ohne Fach".
    @discardableResult
    public mutating func assign(_ deadlineID: UUID, to subjectID: UUID?, rememberCourse: Bool) -> Int {
        guard let i = deadlines.firstIndex(where: { $0.id == deadlineID }) else { return 0 }
        let previous = deadlines[i].subjectID
        if previous != subjectID {
            if let alias = deadlines[i].learnedAlias, let previous,
               let si = subjects.firstIndex(where: { $0.id == previous }) {
                subjects[si].aliases.removeAll { $0.caseInsensitiveCompare(alias) == .orderedSame }
            }
            for j in deadlines.indices where deadlines[j].assignedAlongWith == deadlineID {
                if deadlines[j].subjectID == previous { deadlines[j].subjectID = nil }
                deadlines[j].assignedAlongWith = nil
            }
            deadlines[i].learnedAlias = nil
        }
        deadlines[i].subjectID = subjectID
        guard rememberCourse, let subjectID, let si = subjects.firstIndex(where: { $0.id == subjectID }),
              let hint = AppData.courseHint(for: deadlines[i]), hint.count >= 3 else { return 0 }
        if !subjects[si].aliases.contains(where: { $0.caseInsensitiveCompare(hint) == .orderedSame }) {
            subjects[si].aliases.append(hint)
            deadlines[i].learnedAlias = hint
        }
        let others = sameCourseIndices(as: i, hint: hint)
        for j in others {
            deadlines[j].subjectID = subjectID
            deadlines[j].assignedAlongWith = deadlineID
        }
        return others.count
    }
}
