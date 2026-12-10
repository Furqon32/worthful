import BackgroundTasks
import Foundation
import SwiftData
import UserNotifications

/// Schedules local reminders for upcoming bills. iOS allows 64 pending local notifications per app,
/// so the engine caps the list (default 50) and this replaces all of Worthful's bill reminders each time.
enum BillReminderScheduler {
    static func registerCategories() {
        let markPaid = UNNotificationAction(
            identifier: BillReminderIDs.markPaidAction,
            title: "Mark as Paid",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: BillReminderIDs.category,
            actions: [markPaid],
            intentIdentifiers: [],
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    /// Asks once; afterwards returns the current permission without prompting.
    static func requestAuthorizationIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        case .denied:
            return false
        @unknown default:
            return false
        }
    }

    static func reschedule(_ reminders: [BillReminder]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(BillReminderIDs.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)

        guard !reminders.isEmpty, await requestAuthorizationIfNeeded() else { return }

        for reminder in reminders {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            content.categoryIdentifier = BillReminderIDs.category
            content.threadIdentifier = "worthful.bills"
            content.userInfo = [
                BillReminderIDs.ruleIDKey: reminder.ruleID,
                BillReminderIDs.occurrenceIndexKey: reminder.occurrenceIndex
            ]
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let request = UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger)
            try? await center.add(request)
        }
    }
}

/// Shows reminders while the app is open and handles the "Mark as Paid" action.
@MainActor
final class NotificationResponder: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationResponder()

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        // Copy plain values out before hopping to the main actor.
        guard response.actionIdentifier == BillReminderIDs.markPaidAction else { return }
        let info = response.notification.request.content.userInfo
        guard let ruleID = info[BillReminderIDs.ruleIDKey] as? String,
              let index = info[BillReminderIDs.occurrenceIndexKey] as? Int else { return }

        await Self.markPaid(ruleID: ruleID, occurrenceIndex: index)
    }

    private static func markPaid(ruleID: String, occurrenceIndex: Int) async {
        let context = WorthfulModelContainer.shared.mainContext
        RecurringBillsEngine.markPaidFromNotification(ruleID: ruleID, occurrenceIndex: occurrenceIndex, in: context)
        await BillsMaintenance.refreshReminders(in: context)
    }
}

/// Auto-posting + reminder refresh, run on launch, when the app becomes active, and in background refresh.
@MainActor
enum BillsMaintenance {
    static func run(in context: ModelContext, now: Date = .now) async {
        _ = try? RecurringBillsEngine.postDueAutoRules(in: context, asOf: now)
        NetWorthEngine.recordSnapshots(in: context, now: now)
        await refreshReminders(in: context, now: now)
    }

    static func refreshReminders(in context: ModelContext, now: Date = .now) async {
        let spaces = (try? context.fetch(FetchDescriptor<Space>())) ?? []
        let reminders = RecurringBillsEngine.reminders(for: spaces, asOf: now)
        await BillReminderScheduler.reschedule(reminders)
    }
}

/// Daily background refresh so auto-post bills are logged even if the app isn't opened.
/// Requires "Background fetch" mode and this identifier in Info.plist (see README).
enum BackgroundRefresh {
    static let identifier = "com.worthful.app.refresh"

    static func schedule(calendar: Calendar = .current) {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        let tomorrow = calendar.addingDays(1, to: calendar.startOfDay(for: .now))
        request.earliestBeginDate = calendar.date(byAdding: .hour, value: 6, to: tomorrow)
        try? BGTaskScheduler.shared.submit(request)
    }

    @MainActor
    static func run() async {
        schedule()
        await BillsMaintenance.run(in: WorthfulModelContainer.shared.mainContext)
    }
}
