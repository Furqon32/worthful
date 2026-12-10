import Foundation
import SwiftData

/// A scheduled bill, subscription, income or transfer.
///
/// Progress is tracked by `nextIndex` (the next occurrence number of the schedule) rather than a
/// stored date, so month-end clamping never drifts and "paid"/"skipped" are just `nextIndex += 1`.
@Model
final class RecurringRule {
    var uuid: UUID = UUID()
    var name: String = ""
    var kindRaw: String = TransactionKind.expense.rawValue
    /// Expected amount in `currencyCode` (positive).
    var amount: Decimal = 0
    var currencyCode: String = "USD"
    var note: String = ""

    // MARK: Schedule
    var frequencyRaw: String = RecurrenceFrequency.monthly.rawValue
    var interval: Int = 1
    /// First occurrence (its day-of-month is kept for monthly/yearly rules).
    var anchorDate: Date = Date.now
    var endDate: Date? = nil
    var weekendAdjustmentRaw: String = WeekendAdjustment.none.rawValue
    /// Occurrence number of the next unpaid/unskipped due date.
    var nextIndex: Int = 0
    var isActive: Bool = true

    // MARK: Automation
    /// Post the transaction automatically on the due date.
    var autoPost: Bool = false
    var remindersEnabled: Bool = true
    var reminderDaysBefore: Int = 1
    var reminderHour: Int = 9
    var reminderMinute: Int = 0
    var createdAt: Date = Date.now

    // MARK: Relationships (inverses declared on the other side)
    var space: Space?
    var account: FinancialAccount?
    var transferToAccount: FinancialAccount?
    var category: BudgetCategory?

    @Relationship(deleteRule: .nullify, inverse: \Transaction.recurringRule)
    var postedTransactions: [Transaction]? = []

    init(
        name: String,
        kind: TransactionKind,
        amount: Decimal,
        currencyCode: String,
        frequency: RecurrenceFrequency,
        interval: Int = 1,
        anchorDate: Date
    ) {
        self.name = name
        self.kindRaw = kind.rawValue
        self.amount = abs(amount)
        self.currencyCode = currencyCode.uppercased()
        self.frequencyRaw = frequency.rawValue
        self.interval = max(1, interval)
        self.anchorDate = anchorDate
        self.createdAt = .now
    }
}

extension RecurringRule {
    var kind: TransactionKind {
        get { TransactionKind(rawValue: kindRaw) ?? .expense }
        set { kindRaw = newValue.rawValue }
    }

    var frequency: RecurrenceFrequency {
        get { RecurrenceFrequency(rawValue: frequencyRaw) ?? .monthly }
        set { frequencyRaw = newValue.rawValue }
    }

    var weekendAdjustment: WeekendAdjustment {
        get { WeekendAdjustment(rawValue: weekendAdjustmentRaw) ?? .none }
        set { weekendAdjustmentRaw = newValue.rawValue }
    }

    var displayName: String { name.isEmpty ? "Recurring \(kind.rawValue)" : name }

    var baseCurrencyCode: String { space?.baseCurrencyCode ?? currencyCode }

    func schedule(calendar: Calendar = .current) -> RecurrenceSchedule {
        RecurrenceSchedule(
            frequency: frequency,
            interval: interval,
            anchor: anchorDate,
            endDate: endDate,
            weekendAdjustment: weekendAdjustment,
            weekendWeekdays: Set(space?.weekendWeekdays ?? [1, 7]),
            calendar: calendar
        )
    }

    /// Next due date, or `nil` if paused or ended.
    func nextDueDate(calendar: Calendar = .current) -> Date? {
        guard isActive else { return nil }
        return schedule(calendar: calendar).occurrence(at: nextIndex)
    }

    /// Expected amount in the Space's base currency (uses the Space's stored rate; 1:1 if unknown).
    var estimatedBaseAmount: Decimal {
        let rate = space?.exchangeRate(toBaseFrom: currencyCode) ?? 1
        return MoneyMath.convertToBase(amount, rate: rate, baseCurrencyCode: baseCurrencyCode)
    }

    var hasKnownExchangeRate: Bool {
        space?.exchangeRate(toBaseFrom: currencyCode) != nil
    }
}
