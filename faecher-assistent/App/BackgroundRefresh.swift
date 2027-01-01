import Foundation
import BackgroundTasks
import FaecherCore

/// iOS wakes the app now and then (when it decides: battery, usage) to fetch the saved iCal link.
/// Same 6-hour rule as on app start; afterwards the widget and the reminders are brought up to date.
enum BackgroundRefresh {
    static let identifier = "de.maxkoch.faecher.refresh"

    /// The app's store, set at launch (also when iOS launches the app only for this task).
    @MainActor static weak var store: Store?

    /// Asks for the next wake-up. iOS treats the date as "not before", never as a promise.
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: AutoRefresh.interval)
        try? BGTaskScheduler.shared.submit(request)
    }

    @MainActor static func run() async {
        schedule()
        guard let store else { return }
        store.reloadIfNeeded()
        // Locked before the first unlock: the data can't be read, so leave widget and reminders as they are.
        // From a newer app version: read-only, leave everything as it is.
        guard store.isLoaded, !store.isReadOnly else { return }
        await store.refreshCalendarIfDue()
        await store.refreshMoodleInBackground()
        store.publishWidgetSnapshot()
        await Reminders.reschedule(store.data, now: Date())
    }
}
