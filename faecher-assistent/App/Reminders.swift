import Foundation
import UserNotifications
import FaecherCore

/// Local reminders, no server. What and when is planned in the core (`ReminderPlan`).
enum Reminders {
    static func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// Newly cancelled lessons, all in one. Only where notifications are allowed already: nobody is asked because of this.
    static func tell(_ cancelled: [CancelledLessons], now: Date, schedule: Schedule) async {
        guard let text = CancellationText.notification(cancelled, now: now, schedule: schedule) else { return }
        let center = UNUserNotificationCenter.current(), status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        let content = UNMutableNotificationContent()
        (content.title, content.body) = (text.title, text.body)
        if CancellationText.isQuiet(now, calendar: schedule.calendar) { content.interruptionLevel = .passive } else { content.sound = .default }
        try? await center.add(UNNotificationRequest(identifier: "ausfall-\(Int(now.timeIntervalSince1970))", content: content, trigger: nil))
    }

    static func reschedule(_ data: AppData, now: Date) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        center.removeAllPendingNotificationRequests()
        for r in ReminderPlan.make(data, now: now, calendar: Calendar.current) {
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
