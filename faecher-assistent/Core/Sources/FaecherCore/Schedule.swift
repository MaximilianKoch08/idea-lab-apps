import Foundation

/// Groups deadlines the way a student thinks about them.
public enum DueBucket: Int, CaseIterable, Sendable, Comparable {
    case overdue, today, tomorrow, thisWeek, nextWeek, later

    public var title: String {
        switch self {
        case .overdue: return "Überfällig"
        case .today: return "Heute"
        case .tomorrow: return "Morgen"
        case .thisWeek: return "Diese Woche"
        case .nextWeek: return "Nächste Woche"
        case .later: return "Später"
        }
    }

    public static func < (a: DueBucket, b: DueBucket) -> Bool { a.rawValue < b.rawValue }
}

public struct Schedule: Sendable {
    public var calendar: Calendar

    public init(calendar: Calendar = Schedule.germanCalendar()) {
        self.calendar = calendar
    }

    public static func germanCalendar(timeZone: TimeZone = .current) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "de_DE")
        c.timeZone = timeZone
        c.firstWeekday = 2 // Monday
        c.minimumDaysInFirstWeek = 4
        return c
    }

    /// Whole calendar days from `now` to `date` (negative when in the past).
    public func dayDistance(from now: Date, to date: Date) -> Int {
        let a = calendar.startOfDay(for: now)
        let b = calendar.startOfDay(for: date)
        return calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }

    public func isOverdue(_ d: Deadline, now: Date) -> Bool {
        guard !d.done else { return false }
        if d.allDay { return dayDistance(from: now, to: d.due) < 0 }
        return d.due < now
    }

    public func bucket(for d: Deadline, now: Date) -> DueBucket {
        if isOverdue(d, now: now) { return .overdue }
        let days = dayDistance(from: now, to: d.due)
        if days <= 0 { return .today }
        if days == 1 { return .tomorrow }
        let weekNow = calendar.dateInterval(of: .weekOfYear, for: now)
        if let w = weekNow, d.due < w.end { return .thisWeek }
        if let w = weekNow, let next = calendar.date(byAdding: .day, value: 7, to: w.end), d.due < next { return .nextWeek }
        return .later
    }

    /// Open deadlines grouped by bucket, each group sorted by due date.
    public func grouped(_ deadlines: [Deadline], now: Date, includeDone: Bool = false) -> [(DueBucket, [Deadline])] {
        let open = deadlines.filter { includeDone || !$0.done }
        let dict = Dictionary(grouping: open) { bucket(for: $0, now: now) }
        return DueBucket.allCases.compactMap { b in
            guard let items = dict[b], !items.isEmpty else { return nil }
            return (b, items.sorted { $0.due < $1.due })
        }
    }

    /// "heute", "morgen", "in 3 Tagen", "in 2 Wochen", "gestern", "seit 4 Tagen".
    public func relativeLabel(for date: Date, now: Date) -> String {
        let days = dayDistance(from: now, to: date)
        switch days {
        case 0: return "heute"
        case 1: return "morgen"
        case 2: return "übermorgen"
        case -1: return "gestern"
        case let n where n < -1: return "seit \(-n) Tagen"
        case let n where n < 14: return "in \(n) Tagen"
        default:
            let weeks = days / 7
            return "in \(weeks) Wochen"
        }
    }

    /// For an overdue deadline: "seit 08:00 überfällig" (earlier today), "seit gestern überfällig", "seit 3 Tagen überfällig".
    public func overdueLabel(for d: Deadline, now: Date) -> String {
        let days = dayDistance(from: now, to: d.due)
        if days >= 0 {
            let h = calendar.component(.hour, from: d.due)
            let m = calendar.component(.minute, from: d.due)
            return "seit \(Schedule.two(h)):\(Schedule.two(m)) überfällig"
        }
        if days == -1 { return "seit gestern überfällig" }
        return "seit \(-days) Tagen überfällig"
    }

    /// "Mo 14.12." / "Mo 14.12. · 08:00".
    public func shortDate(_ d: Deadline) -> String {
        let wd = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"][calendar.component(.weekday, from: d.due) - 1]
        let day = calendar.component(.day, from: d.due)
        let month = calendar.component(.month, from: d.due)
        var s = "\(wd) \(Schedule.two(day)).\(Schedule.two(month))."
        if !d.allDay {
            let h = calendar.component(.hour, from: d.due)
            let m = calendar.component(.minute, from: d.due)
            s += " · \(Schedule.two(h)):\(Schedule.two(m))"
        }
        return s
    }

    static func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
}
