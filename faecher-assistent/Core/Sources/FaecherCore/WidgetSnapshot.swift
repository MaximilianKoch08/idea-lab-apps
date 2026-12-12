import Foundation

/// What the home-screen widget needs, written by the app into the shared App Group container.
/// Kept small and self-contained: the widget never reads the full app data.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public static let appGroup = "group.de.maxkoch.faecher"
    public static let fileName = "widget.json"

    public struct Item: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        public var title: String
        public var kind: DeadlineKind
        public var due: Date
        public var allDay: Bool
        /// nil when the deadline has no subject.
        public var subjectName: String?
        public var subjectShort: String?
        public var colorIndex: Int?

        public init(id: UUID, title: String, kind: DeadlineKind, due: Date, allDay: Bool,
                    subjectName: String?, subjectShort: String?, colorIndex: Int?) {
            self.id = id
            self.title = title
            self.kind = kind
            self.due = due
            self.allDay = allDay
            self.subjectName = subjectName
            self.subjectShort = subjectShort
            self.colorIndex = colorIndex
        }

        var asDeadline: Deadline {
            Deadline(id: id, subjectID: nil, title: title, kind: kind, due: due, allDay: allDay)
        }
    }

    /// Open deadlines, sorted by due date: recent overdue ones and the nearest upcoming ones.
    public var items: [Item]
    public var hasSubjects: Bool
    /// True when the student has deadlines at all (open or done), to tell "all done" from "nothing entered yet".
    public var hasAnyDeadline: Bool
    public var generatedAt: Date

    public init(items: [Item], hasSubjects: Bool, hasAnyDeadline: Bool, generatedAt: Date) {
        self.items = items
        self.hasSubjects = hasSubjects
        self.hasAnyDeadline = hasAnyDeadline
        self.generatedAt = generatedAt
    }

    /// Takes enough open deadlines that the widget stays right for a few days without the app being opened:
    /// overdue ones from the last 14 days (older ones are stale, not urgent) and the next 12 upcoming.
    public static func make(from data: AppData, now: Date, schedule: Schedule = Schedule()) -> WidgetSnapshot {
        let open = data.deadlines.filter { !$0.done }
        let overdue = open.filter { schedule.isOverdue($0, now: now) && schedule.dayDistance(from: now, to: $0.due) >= -14 }
        let upcoming = open.filter { !schedule.isOverdue($0, now: now) }.sorted { $0.due < $1.due }.prefix(12)
        let items = (overdue + upcoming).sorted { $0.due < $1.due }.map { d -> Item in
            let s = data.subject(d.subjectID)
            return Item(id: d.id, title: d.title, kind: d.kind, due: d.due, allDay: d.allDay,
                        subjectName: s?.name, subjectShort: s?.short, colorIndex: s?.colorIndex)
        }
        return WidgetSnapshot(items: items, hasSubjects: !data.subjects.isEmpty,
                              hasAnyDeadline: !data.deadlines.isEmpty, generatedAt: now)
    }

    public struct Selection: Equatable, Sendable {
        public var items: [Item]
        public var overdueCount: Int
        /// Open deadlines in the snapshot that did not fit.
        public var moreCount: Int
    }

    /// What the widget shows at `now`: overdue first (most recent first), then the nearest upcoming.
    /// Overdue rows take at most `limit - 1` places while something upcoming exists, so old misses never
    /// hide what is due next.
    public func selection(now: Date, limit: Int = 3, schedule: Schedule = Schedule()) -> Selection {
        let overdue = items.filter { schedule.isOverdue($0.asDeadline, now: now) }.sorted { $0.due > $1.due }
        let upcoming = items.filter { !schedule.isOverdue($0.asDeadline, now: now) }.sorted { $0.due < $1.due }
        let overdueSlots = upcoming.isEmpty ? limit : max(0, limit - 1)
        let shownOverdue = Array(overdue.prefix(overdueSlots))
        let shownUpcoming = Array(upcoming.prefix(limit - shownOverdue.count))
        let shown = shownOverdue + shownUpcoming
        return Selection(items: shown, overdueCount: overdue.count, moreCount: items.count - shown.count)
    }

    /// Moments at which the widget's text changes on its own: midnights ("morgen" → "heute") and the due
    /// times of timed deadlines (they turn overdue). Sorted, after `now`, at most `max`.
    public func changeDates(after now: Date, days: Int = 3, max: Int = 12, schedule: Schedule = Schedule()) -> [Date] {
        let cal = schedule.calendar
        let start = cal.startOfDay(for: now)
        var dates: [Date] = (1...days).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        let horizon = dates.last ?? now
        for i in items where !i.allDay && i.due > now && i.due <= horizon {
            dates.append(i.due.addingTimeInterval(1))
        }
        return Array(Set(dates)).filter { $0 > now }.sorted().prefix(max).map { $0 }
    }

    public func encoded() -> Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    public static func decode(_ data: Data) -> WidgetSnapshot? {
        try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}
