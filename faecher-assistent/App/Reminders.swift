import Foundation
import UserNotifications
import FaecherCore

/// Local reminders, no server: 18:00 the evening before each open deadline, and 3 days before a Klausur.
enum Reminders {
    static func plan(_ data: AppData, now: Date, calendar: Calendar = .current) -> [(id: String, at: Date, title: String, body: String)] {
        var out: [(String, Date, String, String)] = []
        for d in data.deadlines where !d.done && d.due > now {
            let subject = data.subject(d.subjectID)?.name ?? "Ohne Fach"
            let dayStart = calendar.startOfDay(for: d.due)
            let offsets = (d.kind == .klausur || d.kind == .test) ? [1, 3] : [1]
            for days in offsets {
                guard let day = calendar.date(byAdding: .day, value: -days, to: dayStart),
                      let at = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day), at > now else { continue }
                let when = days == 1 ? "morgen" : "in \(days) Tagen"
                out.append(("\(d.id)-\(days)", at, "\(d.kind.label) \(when): \(subject)", d.title))
            }
        }
        // iOS keeps at most 64 pending notifications.
        return out.sorted { $0.1 < $1.1 }.prefix(60).map { (id: $0.0, at: $0.1, title: $0.2, body: $0.3) }
    }

    static func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    static func reschedule(_ data: AppData, now: Date) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        center.removeAllPendingNotificationRequests()
        for r in plan(data, now: now) {
            let content = UNMutableNotificationContent()
            content.title = r.title
            content.body = r.body
            content.sound = .default
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: r.at)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: r.id, content: content, trigger: trigger))
        }
    }
}
