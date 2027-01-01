import Foundation

/// A lesson or lecture entered by hand. It takes place every week, or every other one.
public struct Lesson: Codable, Hashable, Identifiable, Sendable {
    public enum Weeks: String, Codable, CaseIterable, Sendable {
        case every, odd, even

        public var label: String {
            switch self {
            case .every: return "Jede Woche"
            case .odd: return "Ungerade Wochen"
            case .even: return "Gerade Wochen"
            }
        }
    }

    public var id: UUID
    public var subjectID: UUID?
    /// What it is besides the subject ("Übung"), or its name without one. May be empty.
    public var title: String
    public var room: String
    /// 1 = Monday … 7 = Sunday.
    public var weekday: Int
    /// Minutes after midnight.
    public var start: Int
    public var end: Int
    public var weeks: Weeks
    /// Days it does not take place, as 20261224.
    public var skipped: [Int]

    public init(id: UUID = UUID(), subjectID: UUID?, title: String = "", room: String = "", weekday: Int, start: Int, end: Int, weeks: Weeks = .every, skipped: [Int] = []) {
        self.id = id
        self.subjectID = subjectID
        self.title = title
        self.room = room
        self.weekday = weekday
        self.start = start
        self.end = end
        self.weeks = weeks
        self.skipped = skipped
    }
}

/// A lesson from a calendar, with its date: what WebUntis and universities send. Changes come with the next import.
public struct CalendarLesson: Codable, Hashable, Identifiable, Sendable {
    public var title: String
    public var subjectID: UUID?
    public var room: String
    public var start: Date
    public var end: Date
    public var isCancelled: Bool
    public var feed: CalendarFeed
    public var id: String { "\(feed.rawValue)|\(title)|\(Int(start.timeIntervalSince1970))|\(room)" }

    public init(title: String, subjectID: UUID? = nil, room: String = "", start: Date, end: Date, isCancelled: Bool = false, feed: CalendarFeed = .first) {
        self.title = title
        self.subjectID = subjectID
        self.room = room
        self.start = start
        self.end = end
        self.isCancelled = isCancelled
        self.feed = feed
    }
}

// MARK: From the calendar

extension CalendarImporter {
    /// The timetable of a calendar: every lesson from two months ago to ten months ahead, series written out.
    public func timetable(in events: [CalendarEvent], subjects: [Subject], names: [String: UUID] = [:], now: Date, feed: CalendarFeed = .first,
                          calendar: Calendar = Schedule.germanCalendar()) -> [CalendarLesson] {
        let from = now.addingTimeInterval(-60 * 86_400), to = now.addingTimeInterval(300 * 86_400)
        var found: [String: UUID] = [:], looked = Set<String>(), seen = Set<String>(), out: [CalendarLesson] = []
        let indices = lessons(in: events, calendar: calendar)
        // A moved lesson of a series takes the place of the original one.
        var replaced: [String: Set<Date>] = [:]
        for e in events { if let uid = e.uid, let day = e.replaces { replaced[uid, default: []].insert(day) } }
        for i in indices.sorted() {
            let e = events[i], length = (e.end ?? e.start).timeIntervalSince(e.start)
            if looked.insert(e.summary).inserted { found[e.summary] = names[e.summary] ?? match(e, subjects: subjects)?.id }
            let gone = Set(e.exceptions).union(e.replaces == nil ? replaced[e.uid ?? ""] ?? [] : [])
            for start in Recurrence.starts(of: e, from: from, to: to, calendar: calendar) where !gone.contains(start) {
                let l = CalendarLesson(title: e.summary, subjectID: found[e.summary], room: e.location, start: start, end: start.addingTimeInterval(length),
                                       isCancelled: e.isCancelled, feed: feed)
                if seen.insert(l.id).inserted { out.append(l) }
            }
        }
        return out.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }
}

/// RRULE, as far as timetables use it: daily or weekly, with interval, weekdays, an end or a number.
enum Recurrence {
    static func starts(of e: CalendarEvent, from: Date, to: Date, calendar: Calendar) -> [Date] {
        guard let rule = e.rule else { return e.start >= from && e.start <= to ? [e.start] : [] }
        var parts: [String: String] = [:]
        for p in rule.components(separatedBy: ";") {
            let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { parts[kv[0]] = kv[1] }
        }
        let every = max(Int(parts["INTERVAL"] ?? "") ?? 1, 1)
        var most = Int(parts["COUNT"] ?? "") ?? 1000, last = to
        if let until = parts["UNTIL"], let (day, wholeDay) = ICSParser.parseDate(until, params: [:], defaultTZ: calendar.timeZone) {
            last = min(to, wholeDay ? day.addingTimeInterval(86_399) : day)
        }
        var out: [Date] = []
        func take(_ d: Date) {
            guard d >= e.start, most > 0 else { return }
            most -= 1
            if d >= from, d <= last { out.append(d) }
        }
        switch parts["FREQ"] {
        case "DAILY":
            for n in 0..<800 {
                guard let d = calendar.date(byAdding: .day, value: n * every, to: e.start), d <= last, most > 0 else { break }
                take(d)
            }
        case "WEEKLY":
            let names = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"]
            let first = Timetable.weekday(e.start, calendar)
            let days = (parts["BYDAY"]?.components(separatedBy: ",").compactMap { names.firstIndex(of: String($0.suffix(2))).map { $0 + 1 } } ?? []).sorted()
            weeks: for n in 0..<160 {
                for day in days.isEmpty ? [first] : days {
                    guard let d = calendar.date(byAdding: .day, value: n * every * 7 + day - first, to: e.start) else { continue }
                    if d > last || most <= 0 { break weeks }
                    take(d)
                }
            }
        // Rare in a timetable: the first one is at least right.
        default: take(e.start)
        }
        return out
    }
}

// MARK: The plan of a day

/// What stands at one place of the day.
public struct PlanBlock: Identifiable, Equatable, Sendable {
    public enum Kind: Hashable, Sendable { case lesson(UUID), calendarLesson(String), deadline(UUID) }
    public var kind: Kind
    public var subjectID: UUID?
    public var title: String
    /// The name in the calendar, where it is another one.
    public var detail: String = ""
    public var room: String = ""
    /// Minutes after midnight.
    public var start: Int
    public var end: Int
    public var isCancelled = false
    /// Exams and homework of this subject that fall into the lesson.
    public var due: [Deadline] = []
    /// Beside each other where the times overlap: the place, and how many share the width.
    public var column = 0
    public var columns = 1
    public var id: Kind { kind }

    public var time: String { Timetable.clock(start) + "–" + Timetable.clock(end) }
}

public struct DayPlan: Identifiable, Equatable, Sendable {
    public var date: Date
    /// For the whole day, or due so late or early that no hour of the plan fits ("bis 23:59").
    public var wholeDay: [Deadline]
    public var blocks: [PlanBlock]
    public var id: Date { date }
    public var isEmpty: Bool { wholeDay.isEmpty && blocks.isEmpty }
}

public enum Timetable {
    public static func clock(_ minutes: Int) -> String { "\(minutes / 60):" + Schedule.two(minutes % 60) }

    /// 1 = Monday … 7 = Sunday.
    public static func weekday(_ d: Date, _ calendar: Calendar) -> Int { (calendar.component(.weekday, from: d) + 5) % 7 + 1 }
    public static func minutes(_ d: Date, _ calendar: Calendar) -> Int { calendar.component(.hour, from: d) * 60 + calendar.component(.minute, from: d) }
    /// 20261224
    public static func dayNumber(_ d: Date, _ calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return (c.year ?? 0) * 10_000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }
    public static func week(_ d: Date, _ calendar: Calendar) -> Int { calendar.component(.weekOfYear, from: d) }

    public static func takesPlace(_ l: Lesson, on day: Date, calendar: Calendar) -> Bool {
        guard l.weekday == weekday(day, calendar) else { return false }
        switch l.weeks {
        case .every: return true
        case .odd: return week(day, calendar) % 2 == 1
        case .even: return week(day, calendar) % 2 == 0
        }
    }

    /// Without an end a deadline still needs room for its name.
    static let moment = 30
    /// Hours a plan can show. What is due outside of them stands above it.
    static let shown = 6 * 60..<22 * 60

    public static func day(_ date: Date, in data: AppData, calendar: Calendar = Schedule.germanCalendar()) -> DayPlan {
        let day = calendar.startOfDay(for: date), number = dayNumber(day, calendar)
        // A calendar has hundreds of lessons: comparing dates is quick, asking the calendar about each is not.
        let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        var blocks: [PlanBlock] = []
        for l in data.lessons where takesPlace(l, on: day, calendar: calendar) {
            let subject = data.subject(l.subjectID)?.name
            blocks.append(PlanBlock(kind: .lesson(l.id), subjectID: l.subjectID, title: [subject, l.title.isEmpty ? nil : l.title].compactMap { $0 }.joined(separator: " · "),
                                    room: l.room, start: l.start, end: max(l.end, l.start + 5), isCancelled: l.skipped.contains(number)))
        }
        for l in data.calendarLessons where l.start >= day && l.start < next {
            let start = minutes(l.start, calendar)
            let subject = data.subject(l.subjectID)
            // "Mathematik 1 (MA9001) UE": what the calendar calls it says more than the subject alone.
            let says = subject.map { s in ![s.name, s.short].contains { $0.caseInsensitiveCompare(l.title) == .orderedSame } } ?? false
            blocks.append(PlanBlock(kind: .calendarLesson(l.id), subjectID: l.subjectID, title: subject?.name ?? l.title, detail: says ? l.title : "", room: l.room, start: start,
                                    end: min(start + Int(l.end.timeIntervalSince(l.start) / 60), 24 * 60), isCancelled: l.isCancelled))
        }
        var wholeDay: [Deadline] = []
        for d in data.deadlines.sorted(by: { $0.due < $1.due }) where d.due >= day && d.due < next {
            let at = minutes(d.due, calendar)
            guard !d.allDay, shown.contains(at) else { wholeDay.append(d); continue }
            if let subject = d.subjectID, let i = blocks.firstIndex(where: { $0.subjectID == subject && !$0.isCancelled && $0.isLesson && at >= $0.start && at < $0.end }) {
                blocks[i].due.append(d)
                continue
            }
            let end = d.end.flatMap { calendar.isDate($0, inSameDayAs: day) ? minutes($0, calendar) : nil } ?? 0
            blocks.append(PlanBlock(kind: .deadline(d.id), subjectID: d.subjectID, title: d.title, start: at, end: max(end, at + moment), due: [d]))
        }
        return DayPlan(date: day, wholeDay: wholeDay, blocks: besideEachOther(blocks))
    }

    /// Monday to Friday, and the weekend when something is on it or it is now.
    public static func week(of date: Date, in data: AppData, now: Date? = nil, calendar: Calendar = Schedule.germanCalendar()) -> [DayPlan] {
        let all = days(of: date, calendar).map { day($0, in: data, calendar: calendar) }
        let today = now.map { calendar.startOfDay(for: $0) }
        return all.dropFirst(5).contains { !$0.isEmpty || $0.date == today } ? all : Array(all.prefix(5))
    }

    /// The seven days of the week.
    public static func days(of date: Date, _ calendar: Calendar) -> [Date] {
        let monday = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    /// The full hours a plan needs: a whole day, more when something lies outside.
    public static func hours(_ days: [DayPlan]) -> Range<Int> {
        let blocks = days.flatMap(\.blocks)
        let first = blocks.map { $0.start / 60 }.min() ?? 7, last = blocks.map { ($0.end + 59) / 60 }.max() ?? 20
        return min(first, 7)..<min(max(last, 20), 24)
    }

    /// Gives blocks at the same time a column each. Only those that really touch share the width.
    static func besideEachOther(_ blocks: [PlanBlock]) -> [PlanBlock] {
        var out = blocks.sorted { ($0.start, -$0.end, $0.title) < ($1.start, -$1.end, $1.title) }
        var group: [Int] = [], ends: [Int] = [], groupEnd = -1
        func close() { for i in group { out[i].columns = ends.count } }
        for i in out.indices {
            if out[i].start >= groupEnd {
                close()
                (group, ends, groupEnd) = ([], [], -1)
            }
            if let free = ends.firstIndex(where: { $0 <= out[i].start }) { out[i].column = free; ends[free] = out[i].end }
            else { out[i].column = ends.count; ends.append(out[i].end) }
            group.append(i)
            groupEnd = max(groupEnd, out[i].end)
        }
        close()
        return out
    }

    /// Where a tap on an empty place begins: the quarter of an hour below the finger, or right after the lesson just above.
    public static func start(forTap minute: Int, in day: DayPlan) -> Int {
        let quarter = min(max(minute / 15 * 15, 0), 23 * 60 + 45)
        if let before = day.blocks.filter({ $0.isLesson && $0.end <= minute }).map(\.end).max(), minute - before < 30 { return before }
        return quarter
    }

    /// The next lessons in words, for the strong model.
    public static func words(_ data: AppData, from now: Date, days: Int = 7, subject: UUID? = nil, calendar: Calendar = Schedule.germanCalendar()) -> [String] {
        let schedule = Schedule(calendar: calendar)
        return (0..<days).compactMap { calendar.date(byAdding: .day, value: $0, to: now) }.compactMap { d in
            let lessons = day(d, in: data, calendar: calendar).blocks.filter { $0.isLesson && (subject == nil || $0.subjectID == subject) }
            guard !lessons.isEmpty else { return nil }
            let date = schedule.shortDate(Deadline(subjectID: nil, title: "", kind: .sonstiges, due: d, allDay: true))
            return "- \(date) (\(schedule.relativeLabel(for: d, now: now))): " + lessons.map { b in
                "\(b.time) \(GroundedPrompt.oneLine(b.title, max: 60))" + (b.room.isEmpty ? "" : " (\(GroundedPrompt.oneLine(b.room, max: 30)))") + (b.isCancelled ? " ENTFÄLLT" : "")
            }.joined(separator: ", ")
        }
    }
}

extension PlanBlock {
    public var isLesson: Bool { if case .deadline = kind { return false } else { return true } }
}

extension AppData {
    /// Holidays, a school trip: the lessons entered by hand don't take place on these days, or do again.
    public mutating func setFree(_ days: [Date], _ isFree: Bool, calendar: Calendar = Schedule.germanCalendar()) {
        for day in days {
            let n = Timetable.dayNumber(day, calendar)
            for i in lessons.indices where Timetable.takesPlace(lessons[i], on: day, calendar: calendar) {
                lessons[i].skipped.removeAll { $0 == n }
                if isFree { lessons[i].skipped.append(n) }
            }
        }
    }

    /// "Diese Stunde gehört zu …": for all lessons of that name, also in later imports.
    public mutating func assignLessons(named title: String, to subject: UUID?) {
        lessonNames[title] = subject
        for i in calendarLessons.indices where calendarLessons[i].title == title { calendarLessons[i].subjectID = subject }
    }

    /// After a subject was added or renamed: lessons without one may belong to it.
    public mutating func matchLessons() {
        var found: [String: UUID] = [:], looked = Set<String>()
        for i in calendarLessons.indices where calendarLessons[i].subjectID == nil {
            let l = calendarLessons[i]
            if looked.insert(l.title).inserted {
                let e = CalendarEvent(uid: nil, summary: l.title, description: "", categories: [], start: l.start, allDay: false)
                found[l.title] = lessonNames[l.title] ?? CalendarImporter().match(e, subjects: subjects)?.id
            }
            calendarLessons[i].subjectID = found[l.title]
        }
    }
}
