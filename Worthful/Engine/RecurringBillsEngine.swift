import Foundation
import SwiftData

/// One due occurrence of a recurring rule.
struct UpcomingBill: Identifiable {
    let rule: RecurringRule
    /// Occurrence number in the rule's schedule.
    let index: Int
    let dueDate: Date

    var id: String { "\(rule.uuid.uuidString)-\(index)" }
    /// Only the rule's next occurrence can be paid or skipped.
    var isNext: Bool { index == rule.nextIndex }
}

/// A local notification to schedule. Plain values so it can cross into the notification scheduler.
struct BillReminder: Hashable, Sendable {
    let identifier: String
    let title: String
    let body: String
    let fireDate: Date
    let ruleID: String
    let occurrenceIndex: Int
}

@MainActor
enum RecurringBillsEngine {
    // MARK: Queries

    /// Occurrences from each rule's next index through `end`. With `includeOverdue`, unpaid
    /// occurrences before `start` are included too.
    static func upcoming(
        for rules: [RecurringRule],
        from start: Date,
        through end: Date,
        includeOverdue: Bool,
        calendar: Calendar = .current,
        perRuleLimit: Int = 60
    ) -> [UpcomingBill] {
        let startDay = calendar.startOfDay(for: start)
        var result: [UpcomingBill] = []
        for rule in rules where rule.isActive {
            let schedule = rule.schedule(calendar: calendar)
            var index = max(0, rule.nextIndex)
            var count = 0
            while count < perRuleLimit, let due = schedule.occurrence(at: index), due <= end {
                if includeOverdue || due >= startDay {
                    result.append(UpcomingBill(rule: rule, index: index, dueDate: due))
                }
                index += 1
                count += 1
            }
        }
        return result.sorted { $0.dueDate < $1.dueDate }
    }

    static func upcoming(
        in space: Space,
        from start: Date,
        through end: Date,
        includeOverdue: Bool = true,
        calendar: Calendar = .current
    ) -> [UpcomingBill] {
        upcoming(for: space.recurringRules ?? [], from: start, through: end, includeOverdue: includeOverdue, calendar: calendar)
    }

    /// Unposted expense bills due before next payday (including overdue ones), in base currency.
    /// Safe-to-spend reserves this amount; once a bill is posted it becomes "spent" instead.
    static func committedUpcoming(in space: Space, cycle: PaydayCycle, asOf: Date, calendar: Calendar = .current) -> Decimal {
        let lastDay = calendar.addingDays(-1, to: cycle.end)
        let bills = upcoming(in: space, from: asOf, through: lastDay, includeOverdue: true, calendar: calendar)
            .filter { $0.rule.kind == .expense }
        return MoneyMath.round(MoneyMath.sum(bills.map { $0.rule.estimatedBaseAmount }), currencyCode: space.baseCurrencyCode)
    }

    /// Average monthly cost/income of a rule in base currency.
    static func monthlyEquivalent(of rule: RecurringRule) -> Decimal {
        let amount = rule.estimatedBaseAmount
        let interval = Decimal(max(1, rule.interval))
        let monthly: Decimal
        switch rule.frequency {
        case .daily: monthly = amount * 365 / 12 / interval
        case .weekly: monthly = amount * 52 / 12 / interval
        case .monthly: monthly = amount / interval
        case .yearly: monthly = amount / 12 / interval
        }
        return MoneyMath.round(monthly, currencyCode: rule.baseCurrencyCode)
    }

    // MARK: Posting

    /// Records occurrence `index` as a transaction and moves the rule past it.
    @discardableResult
    static func post(
        _ rule: RecurringRule,
        index: Int,
        on date: Date,
        amount: Decimal? = nil,
        in context: ModelContext
    ) -> Transaction? {
        guard let account = rule.account else { return nil }
        let transaction = Ledger.record(
            rule.kind,
            amount: amount ?? rule.amount,
            currencyCode: rule.currencyCode,
            date: date,
            merchant: rule.displayName,
            note: rule.note,
            account: account,
            transferTo: rule.transferToAccount,
            category: rule.category,
            source: .recurring,
            in: context
        )
        transaction.recurringRule = rule
        rule.nextIndex = max(rule.nextIndex, index + 1)
        return transaction
    }

    /// One-tap "Paid": logs the next occurrence (optionally with a different amount).
    @discardableResult
    static func markNextPaid(
        _ rule: RecurringRule,
        amount: Decimal? = nil,
        on date: Date = .now,
        in context: ModelContext,
        calendar: Calendar = .current
    ) throws -> Transaction? {
        guard rule.nextDueDate(calendar: calendar) != nil else { return nil }
        let transaction = post(rule, index: rule.nextIndex, on: date, amount: amount, in: context)
        try context.save()
        return transaction
    }

    static func skipNext(_ rule: RecurringRule, in context: ModelContext) throws {
        rule.nextIndex += 1
        try context.save()
    }

    /// Posts every auto-post occurrence due on or before `asOf` (catching up after days offline).
    @discardableResult
    static func postDueAutoRules(in context: ModelContext, asOf: Date, calendar: Calendar = .current) throws -> Int {
        let descriptor = FetchDescriptor<RecurringRule>(
            predicate: #Predicate<RecurringRule> { $0.autoPost == true && $0.isActive == true }
        )
        let rules = try context.fetch(descriptor)
        var posted = 0
        for rule in rules where rule.account != nil {
            let schedule = rule.schedule(calendar: calendar)
            var guardCount = 0
            while guardCount < 400, let due = schedule.occurrence(at: rule.nextIndex), due <= asOf {
                let morning = calendar.date(byAdding: .hour, value: 9, to: due) ?? due
                post(rule, index: rule.nextIndex, on: min(morning, asOf), in: context)
                posted += 1
                guardCount += 1
            }
        }
        if posted > 0 { try context.save() }
        return posted
    }

    /// Handles the "Mark as Paid" notification action. Ignored if that occurrence was already handled.
    @discardableResult
    static func markPaidFromNotification(ruleID: String, occurrenceIndex: Int, in context: ModelContext) -> Bool {
        guard let uuid = UUID(uuidString: ruleID) else { return false }
        let descriptor = FetchDescriptor<RecurringRule>(predicate: #Predicate<RecurringRule> { $0.uuid == uuid })
        guard let rule = try? context.fetch(descriptor).first, rule.nextIndex == occurrenceIndex else { return false }
        return (try? markNextPaid(rule, in: context)) != nil
    }

    // MARK: Reminders

    static func reminders(
        for spaces: [Space],
        asOf: Date,
        calendar: Calendar = .current,
        horizonDays: Int = 60,
        maxCount: Int = 50
    ) -> [BillReminder] {
        let horizon = calendar.addingDays(horizonDays, to: calendar.startOfDay(for: asOf))
        var result: [BillReminder] = []
        for space in spaces {
            let rules = (space.recurringRules ?? []).filter(\.remindersEnabled)
            for bill in upcoming(for: rules, from: asOf, through: horizon, includeOverdue: false, calendar: calendar) {
                let rule = bill.rule
                let daysBefore = max(0, rule.reminderDaysBefore)
                let remindDay = calendar.addingDays(-daysBefore, to: calendar.startOfDay(for: bill.dueDate))
                let fireDate = calendar.date(bySettingHour: min(max(rule.reminderHour, 0), 23),
                                             minute: min(max(rule.reminderMinute, 0), 59),
                                             second: 0, of: remindDay) ?? remindDay
                guard fireDate > asOf else { continue }

                let when: String = switch daysBefore {
                case 0: "today"
                case 1: "tomorrow"
                default: "in \(daysBefore) days"
                }
                let verb = rule.kind == .income ? "expected" : "due"
                var body = "\(rule.amount.formattedCurrency(rule.currencyCode))"
                if let account = rule.account { body += " · \(account.name)" }
                body += " · \(bill.dueDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))"
                if rule.autoPost { body += " · logs automatically" }

                result.append(BillReminder(
                    identifier: "\(BillReminderIDs.prefix)\(rule.uuid.uuidString)-\(bill.index)",
                    title: "\(rule.displayName) \(verb) \(when)",
                    body: body,
                    fireDate: fireDate,
                    ruleID: rule.uuid.uuidString,
                    occurrenceIndex: bill.index
                ))
            }
        }
        return Array(result.sorted { $0.fireDate < $1.fireDate }.prefix(maxCount))
    }
}

/// Identifiers shared by the engine and the notification layer.
enum BillReminderIDs {
    static let prefix = "worthful.bill."
    static let category = "WORTHFUL_BILL"
    static let markPaidAction = "WORTHFUL_MARK_PAID"
    static let ruleIDKey = "ruleID"
    static let occurrenceIndexKey = "occurrenceIndex"
}
