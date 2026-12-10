import SwiftData
import SwiftUI
import UserNotifications

@main
struct WorthfulApp: App {
    init() {
        UNUserNotificationCenter.current().delegate = NotificationResponder.shared
        BillReminderScheduler.registerCategories()
    }

    var body: some Scene {
        WindowGroup {
            DashboardView()
        }
        .modelContainer(WorthfulModelContainer.shared)
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await BackgroundRefresh.run()
        }
    }
}
