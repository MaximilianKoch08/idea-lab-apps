import Foundation

/// Lessons that were in the timetable and no longer take place. What a calendar says itself ("STATUS:CANCELLED", "entfällt" in the name) is certain;
/// some calendars just leave the lesson out, and then the app only says that it is gone.
public struct CancelledLessons: Identifiable, Equatable, Sendable {
    /// "Physik", or the name in the calendar where no subject is known.
    public var name: String
    public var subjectID: UUID?
    public var start: Date
    public var end: Date
    /// Lessons right after each other count as one entry.
    public var count: Int
    /// Not marked as cancelled, only gone from the calendar.
    public var isMissing: Bool
    public var foundAt: Date
    public var id: String { "\(name)|\(Int(start.timeIntervalSince1970))" }

    public var title: String { "\(name) entfällt" + (isMissing ? " wohl" : "") }
}

extension CalendarLesson {
    /// "Mathe entfällt" is still "Mathe".
    func isSame(as other: CalendarLesson) -> Bool {
        guard start == other.start else { return false }
        if title == other.title { return true }
        let (long, short) = title.count > other.title.count ? (self, other) : (other, self)
        return CalendarLesson.saysCancelled(long.title) && CalendarImporter.containsRun(CalendarImporter.tokens(long.title), CalendarImporter.tokens(short.title))
    }

    /// A name that says so itself, where the calendar has no mark for it.
    static func saysCancelled(_ title: String) -> Bool {
        let words = CalendarImporter.tokens(title)
        return words.contains { ["entfällt", "entfall", "ausfall", "abgesagt", "cancelled", "canceled"].contains($0) } || CalendarImporter.containsRun(words, ["fällt", "aus"])
    }

    func overlaps(_ other: CalendarLesson) -> Bool { start < other.end && other.start < end }
}

extension AppData {
    /// Marks in `new` what was cancelled since the last time, and keeps lessons that are just gone as cancelled ones.
    /// Careful on purpose: a wrong "entfällt" costs more than a missing one. Nothing is said when the calendar came back empty, ends
    /// earlier than before, no longer knows the name at all, has something else at that time, or when a large part is gone.
    func comparedLessons(_ new: [CalendarLesson], feed: CalendarFeed, now: Date, calendar: Calendar) -> [CalendarLesson] {
        let old = calendarLessons.filter { $0.feed == feed }
        guard !old.isEmpty, let last = new.map(\.start).max() else { return new }
        let oldAt = Dictionary(grouping: old, by: \.start), newAt = Dictionary(grouping: new, by: \.start)
        let elsewhere = Dictionary(grouping: calendarLessons.filter { $0.feed != feed && !$0.isCancelled }, by: \.start)
        func stillOn(_ l: CalendarLesson) -> Bool { elsewhere[l.start]?.contains { $0.isSame(as: l) } ?? false }
        func inNew(_ l: CalendarLesson) -> Bool { newAt[l.start]?.contains { $0.isSame(as: l) } ?? false }
        var out = new

        // Said by the calendar.
        for i in out.indices where out[i].isCancelled {
            let before = (oldAt[out[i].start] ?? []).filter { $0.isSame(as: out[i]) }
            if before.contains(where: \.isCancelled) {
                out[i].cancelledAt = before.compactMap(\.cancelledAt).min()
            } else if !before.isEmpty, out[i].start > now, !stillOn(out[i]), !(newAt[out[i].start]?.contains { !$0.isCancelled && $0.isSame(as: out[i]) } ?? false) {
                out[i].cancelledAt = now
            }
        }

        // Left out by the calendar.
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last)) ?? last
        var appeared = new.filter { n in !n.isCancelled && !(oldAt[n.start]?.contains { $0.isSame(as: n) && !$0.isCancelled } ?? false) }
        let ahead = old.filter { !$0.isCancelled && $0.start > now && $0.start < end }
        let vanished = ahead.filter { !inNew($0) }
        if vanished.count <= max(3, ahead.count / 3) {
            let names = Set(new.map(\.title))
            for l in vanished where names.contains(l.title) && !stillOn(l) && !appeared.contains(where: l.overlaps) {
                // The same lesson at another time within a week: moved, not cancelled.
                if let i = appeared.firstIndex(where: { $0.title == l.title && abs($0.start.timeIntervalSince(l.start)) < 7 * 86_400 }) { appeared.remove(at: i); continue }
                var gone = l
                (gone.isCancelled, gone.isMissing, gone.cancelledAt) = (true, true, now)
                out.append(gone)
            }
        }
        // Found gone earlier: stays, unless it is back or something else takes place then.
        let oldest = now.addingTimeInterval(-60 * 86_400)
        out += old.filter { l in l.isMissing == true && l.start > oldest && !inNew(l) && !stillOn(l) && !new.contains { !$0.isCancelled && $0.overlaps(l) } }
        return out.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    /// Cancelled lessons that are not over yet, by time. `since`: only what was found after this moment. `at`: in exactly this round.
    public func cancellations(since: Date? = nil, at round: Date? = nil, now: Date, calendar: Calendar = Schedule.germanCalendar()) -> [CancelledLessons] {
        var out: [CancelledLessons] = [], seen = Set<String>()
        for l in calendarLessons.sorted(by: { ($0.start, $0.title) < ($1.start, $1.title) }) where l.isCancelled && l.end > now {
            guard let found = l.cancelledAt, since.map({ found > $0 }) ?? true, round.map({ found == $0 }) ?? true,
                  seen.insert("\(l.title)|\(l.start.timeIntervalSince1970)").inserted else { continue }
            let name = subject(l.subjectID)?.name ?? l.title, missing = l.isMissing == true
            // A double lesson is one thing to know.
            if let i = out.lastIndex(where: { $0.name == name && $0.subjectID == l.subjectID && $0.isMissing == missing && calendar.isDate($0.start, inSameDayAs: l.start) && l.start.timeIntervalSince($0.end) <= 30 * 60 }) {
                out[i].end = max(out[i].end, l.end)
                out[i].count += 1
                out[i].foundAt = max(out[i].foundAt, found)
            } else {
                out.append(CancelledLessons(name: name, subjectID: l.subjectID, start: l.start, end: l.end, count: 1, isMissing: missing, foundAt: found))
            }
        }
        return out
    }
}

public enum CancellationText {
    /// "morgen, 11:30–13:00", "Mo 14.12., 7:45–9:15 · nicht mehr im Kalender"
    public static func detail(_ c: CancelledLessons, now: Date, schedule: Schedule = Schedule()) -> String {
        "\(day(c.start, now, schedule)), \(hours(c, schedule))" + (c.isMissing ? " · nicht mehr im Kalender" : "")
    }

    static func hours(_ c: CancelledLessons, _ s: Schedule) -> String {
        Timetable.clock(Timetable.minutes(c.start, s.calendar)) + "–" + Timetable.clock(Timetable.minutes(c.end, s.calendar))
    }

    static func day(_ d: Date, _ now: Date, _ s: Schedule) -> String {
        (0...1).contains(s.dayDistance(from: now, to: d)) ? s.relativeLabel(for: d, now: now) : s.shortDate(Deadline(subjectID: nil, title: "", kind: .sonstiges, due: d, allDay: true))
    }

    /// The one notification for everything a round has found. nil: nothing.
    public static func notification(_ all: [CancelledLessons], now: Date, schedule: Schedule = Schedule()) -> (title: String, body: String)? {
        guard let first = all.first else { return nil }
        guard all.count > 1 else {
            let away = schedule.dayDistance(from: now, to: first.start), when = day(first.start, now, schedule)
            return ("\(first.name) entfällt \(first.isMissing ? "wohl " : "")\(away > 1 ? "am " : "")\(when)", hours(first, schedule) + (first.isMissing ? ". Steht nicht mehr in deinem Kalender." : ""))
        }
        let shown = all.prefix(all.count == 4 ? 4 : 3).map { "\($0.name) (\(day($0.start, now, schedule)))" }, rest = all.count - shown.count
        let missing = all.allSatisfy(\.isMissing)
        return ("\(all.reduce(0) { $0 + $1.count }) Stunden entfallen" + (missing ? " wohl" : ""),
                shown.joined(separator: ", ") + (rest > 0 ? " und \(rest) weitere" : "") + (missing ? ". Stehen nicht mehr in deinem Kalender." : ""))
    }

    /// At night it only waits on the lock screen.
    public static func isQuiet(_ now: Date, calendar: Calendar = Schedule.germanCalendar()) -> Bool { !(6..<22).contains(calendar.component(.hour, from: now)) }
}
