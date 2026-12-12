import Foundation

/// Local reminders: 18:00 the evening before each open deadline, and also 3 days before a Klausur or Test.
/// Plain calendar entries ("Termin", e.g. a lesson or a school event) get none.
public struct PlannedReminder: Equatable, Sendable {
    public var id: String
    public var at: Date
    public var title: String
    public var body: String
}

public enum ReminderPlan {
    /// iOS keeps at most 64 pending notifications; leave a little room.
    public static let cap = 60

    public static func make(_ data: AppData, now: Date, calendar: Calendar = Schedule.germanCalendar(),
                            cap: Int = ReminderPlan.cap) -> [PlannedReminder] {
        var exams: [PlannedReminder] = []
        var others: [PlannedReminder] = []
        for d in data.deadlines where !d.done && d.due > now && d.kind != .sonstiges {
            let subject = data.subject(d.subjectID)?.name ?? "Ohne Fach"
            let isExam = d.kind == .klausur || d.kind == .test
            let dayStart = calendar.startOfDay(for: d.due)
            for days in isExam ? [1, 3] : [1] {
                guard let day = calendar.date(byAdding: .day, value: -days, to: dayStart),
                      let at = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day), at > now else { continue }
                let when = days == 1 ? "morgen" : "in \(days) Tagen"
                let r = PlannedReminder(id: "\(d.id)-\(days)", at: at, title: "\(d.kind.label) \(when): \(subject)", body: d.title)
                if isExam { exams.append(r) } else { others.append(r) }
            }
        }
        // Exams first, so a long list of homework can never push them past the cap.
        let examPart = exams.sorted { $0.at < $1.at }.prefix(cap)
        let rest = others.sorted { $0.at < $1.at }.prefix(cap - examPart.count)
        return (Array(examPart) + Array(rest)).sorted { $0.at < $1.at }
    }
}
