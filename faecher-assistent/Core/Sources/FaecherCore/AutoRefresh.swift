import Foundation

/// When to fetch the saved iCal link again by itself (app start, back to the foreground).
public enum AutoRefresh {
    /// At most every 6 hours: school calendars rarely change faster, and it saves the student's data plan.
    public static let interval: TimeInterval = 6 * 3600
    /// A timetable on a school day from six in the morning to four: lessons are cancelled at short notice.
    public static func interval(timetable: Bool, now: Date, calendar: Calendar = Schedule.germanCalendar()) -> TimeInterval {
        timetable && Timetable.weekday(now, calendar) <= 5 && (6..<16).contains(calendar.component(.hour, from: now)) ? 3600 : interval
    }
    /// After a failed attempt (offline, server down), wait this long before trying again.
    public static let retryAfterFailure: TimeInterval = 30 * 60

    /// - Parameters:
    ///   - lastSuccess: the last successful import (any source: link, file or automatic).
    ///   - lastAttempt: the last automatic attempt in this app session, successful or not.
    public static func isDue(hasLink: Bool, lastSuccess: Date?, lastAttempt: Date?, now: Date,
                             interval: TimeInterval = AutoRefresh.interval,
                             retryAfterFailure: TimeInterval = AutoRefresh.retryAfterFailure) -> Bool {
        guard hasLink else { return false }
        if let lastAttempt, now >= lastAttempt, now.timeIntervalSince(lastAttempt) < retryAfterFailure { return false }
        guard let lastSuccess else { return true }
        // A clock set back (or a date from another device) must not block refreshing for days.
        if now < lastSuccess { return true }
        return now.timeIntervalSince(lastSuccess) >= interval
    }

    /// "gerade eben", "vor 5 Minuten", "vor 1 Stunde", "vor 3 Stunden", "gestern", "vor 4 Tagen".
    public static func agoLabel(_ date: Date, now: Date, schedule: Schedule = Schedule()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "gerade eben" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return minutes == 1 ? "vor 1 Minute" : "vor \(minutes) Minuten" }
        let hours = minutes / 60
        if hours < 24 && schedule.dayDistance(from: now, to: date) == 0 || hours < 6 {
            return hours == 1 ? "vor 1 Stunde" : "vor \(hours) Stunden"
        }
        let days = -schedule.dayDistance(from: now, to: date)
        if days <= 1 { return "gestern" }
        return "vor \(days) Tagen"
    }
}
