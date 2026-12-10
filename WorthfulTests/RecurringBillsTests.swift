import Foundation
import SwiftData
import Testing
@testable import Worthful

@Suite("Recurrence schedule")
struct RecurrenceScheduleTests {
    let calendar = TestCalendar.calendar

    func schedule(
        _ frequency: RecurrenceFrequency,
        interval: Int = 1,
        anchor: Date,
        end: Date? = nil,
        weekend: WeekendAdjustment = .none,
        weekendDays: Set<Int> = [1, 7]
    ) -> RecurrenceSchedule {
        RecurrenceSchedule(frequency: frequency, interval: interval, anchor: anchor, endDate: end,
                           weekendAdjustment: weekend, weekendWeekdays: weekendDays, calendar: calendar)
    }

    @Test("Monthly on the 31st clamps without drifting")
    func monthlyDay31() {
        let s = schedule(.monthly, anchor: TestCalendar.day(2025, 1, 31))
        #expect((0...4).compactMap { s.occurrence(at: $0) } == [
            TestCalendar.day(2025, 1, 31), TestCalendar.day(2025, 2, 28), TestCalendar.day(2025, 3, 31),
            TestCalendar.day(2025, 4, 30), TestCalendar.day(2025, 5, 31)
        ])
    }

    @Test("Monthly on the 31st lands on Feb 29 in a leap year")
    func monthlyLeapYear() {
        #expect(schedule(.monthly, anchor: TestCalendar.day(2024, 1, 31)).occurrence(at: 1) == TestCalendar.day(2024, 2, 29))
    }

    @Test("Yearly on Feb 29 uses Feb 28 in common years")
    func yearlyLeapDay() {
        let s = schedule(.yearly, anchor: TestCalendar.day(2024, 2, 29))
        #expect(s.occurrence(at: 1) == TestCalendar.day(2025, 2, 28))
        #expect(s.occurrence(at: 4) == TestCalendar.day(2028, 2, 29))
    }

    @Test("Quarterly from Nov 30 keeps day 30")
    func quarterly() {
        let s = schedule(.monthly, interval: 3, anchor: TestCalendar.day(2024, 11, 30))
        #expect(s.occurrence(at: 1) == TestCalendar.day(2025, 2, 28))
        #expect(s.occurrence(at: 2) == TestCalendar.day(2025, 5, 30))
    }

    @Test("Every two weeks")
    func biweekly() {
        let s = schedule(.weekly, interval: 2, anchor: TestCalendar.day(2025, 1, 3))
        #expect(s.occurrence(at: 1) == TestCalendar.day(2025, 1, 17))
        #expect(s.occurrence(at: 2) == TestCalendar.day(2025, 1, 31))
    }

    @Test("Weekend adjustment moves earlier or later")
    func weekendAdjustment() {
        // 1 Feb 2025 is a Saturday.
        let anchor = TestCalendar.day(2025, 2, 1)
        #expect(schedule(.monthly, anchor: anchor, weekend: .previousWeekday).occurrence(at: 0) == TestCalendar.day(2025, 1, 31))
        #expect(schedule(.monthly, anchor: anchor, weekend: .nextWeekday).occurrence(at: 0) == TestCalendar.day(2025, 2, 3))
        #expect(schedule(.monthly, anchor: anchor).occurrence(at: 0) == anchor)

        // Fri/Sat weekend: 25 Apr 2025 (Friday) → Thu 24 or Sun 27.
        let saudiAnchor = TestCalendar.day(2025, 4, 25)
        #expect(schedule(.monthly, anchor: saudiAnchor, weekend: .previousWeekday, weekendDays: [6, 7]).occurrence(at: 0)
                == TestCalendar.day(2025, 4, 24))
        #expect(schedule(.monthly, anchor: saudiAnchor, weekend: .nextWeekday, weekendDays: [6, 7]).occurrence(at: 0)
                == TestCalendar.day(2025, 4, 27))
    }

    @Test("End date stops the schedule")
    func endDate() {
        let s = schedule(.monthly, anchor: TestCalendar.day(2025, 1, 15), end: TestCalendar.day(2025, 3, 20))
        #expect(s.occurrence(at: 2) == TestCalendar.day(2025, 3, 15))
        #expect(s.occurrence(at: 3) == nil)
        #expect(s.firstIndex(onOrAfter: TestCalendar.day(2025, 4, 1)) == nil)
    }

    @Test("First index and ranges")
    func ranges() {
        let s = schedule(.monthly, anchor: TestCalendar.day(2025, 1, 31))
        #expect(s.firstIndex(onOrAfter: TestCalendar.noon(2025, 3, 10)) == 2)
        #expect(s.firstIndex(onOrAfter: TestCalendar.noon(2025, 3, 31)) == 2)
        #expect(s.occurrences(from: TestCalendar.day(2025, 1, 1), through: TestCalendar.day(2025, 3, 31)).count == 3)
    }
}

@MainActor
@Suite("Recurring bills engine")
struct RecurringBillsEngineTests {
    let container: ModelContainer
    let context: ModelContext
    let space: Space
    let debit: FinancialAccount
    let card: FinancialAccount
    let bills: BudgetCategory
    let calendar = TestCalendar.calendar

    init() throws {
        container = try ModelContainer(
            for: WorthfulModelContainer.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = container.mainContext

        space = Space(name: "Test", baseCurrencyCode: "SAR", paydayDay: 25)
        context.insert(space)
        space.setExchangeRate(.money("3.75"), for: "USD")

        debit = FinancialAccount(name: "Debit", accountType: .debitCard, openingBalance: 5_000, sortOrder: 0)
        context.insert(debit)
        debit.space = space

        card = FinancialAccount(name: "Card", accountType: .creditCard, sortOrder: 1)
        context.insert(card)
        card.space = space

        bills = BudgetCategory(name: "Bills", budgetPerCycle: 1_000)
        context.insert(bills)
        bills.space = space
        try context.save()
    }

    @discardableResult
    func makeRule(
        _ name: String,
        kind: TransactionKind = .expense,
        amount: Decimal,
        currency: String = "SAR",
        frequency: RecurrenceFrequency = .monthly,
        interval: Int = 1,
        anchor: Date,
        account: FinancialAccount? = nil,
        autoPost: Bool = false,
        reminders: Bool = false
    ) -> RecurringRule {
        let rule = RecurringRule(name: name, kind: kind, amount: amount, currencyCode: currency,
                                 frequency: frequency, interval: interval, anchorDate: anchor)
        context.insert(rule)
        rule.space = space
        rule.account = account ?? debit
        rule.category = kind == .expense ? bills : nil
        rule.autoPost = autoPost
        rule.remindersEnabled = reminders
        return rule
    }

    @Test("Auto-post catches up on every missed occurrence, once")
    func autoPostCatchUp() throws {
        let netflix = makeRule("Netflix", amount: 45, anchor: TestCalendar.day(2025, 1, 10), account: card, autoPost: true)
        makeRule("Manual", amount: 99, anchor: TestCalendar.day(2025, 1, 5))

        let posted = try RecurringBillsEngine.postDueAutoRules(in: context, asOf: TestCalendar.noon(2025, 3, 15), calendar: calendar)
        #expect(posted == 3)
        #expect(netflix.nextIndex == 3)
        #expect(card.transactions?.count == 3)
        #expect(card.transactions?.allSatisfy { $0.source == .recurring && $0.recurringRule?.name == "Netflix" } == true)
        #expect(debit.transactions?.isEmpty == true) // manual rule untouched

        #expect(try RecurringBillsEngine.postDueAutoRules(in: context, asOf: TestCalendar.noon(2025, 3, 15), calendar: calendar) == 0)
    }

    @Test("Committed bills: unpaid expenses before payday, converted, overdue included")
    func committedUpcoming() {
        let asOf = TestCalendar.noon(2025, 3, 15)
        // Payday 25 → cycle 25 Feb … 24 Mar.
        let cycle = space.paydayCalculator(calendar: calendar).cycle(containing: asOf)
        makeRule("STC", amount: 230, anchor: TestCalendar.day(2025, 3, 20))
        makeRule("iCloud+", amount: .money("3.99"), currency: "USD", anchor: TestCalendar.day(2025, 3, 22))
        makeRule("Water (overdue)", amount: 100, anchor: TestCalendar.day(2025, 3, 1))
        makeRule("Salary", kind: .income, amount: 14_000, anchor: TestCalendar.day(2025, 3, 24))
        makeRule("Gym", amount: 1_200, frequency: .yearly, anchor: TestCalendar.day(2025, 4, 1))

        let committed = RecurringBillsEngine.committedUpcoming(in: space, cycle: cycle, asOf: asOf, calendar: calendar)
        #expect(committed == .money("344.96")) // 230 + 14.96 + 100
    }

    @Test("Mark paid posts and advances; skip only advances")
    func markPaidAndSkip() throws {
        let stc = makeRule("STC", amount: 230, anchor: TestCalendar.day(2025, 3, 20))
        let transaction = try RecurringBillsEngine.markNextPaid(stc, amount: 245, on: TestCalendar.noon(2025, 3, 19),
                                                                in: context, calendar: calendar)
        #expect(transaction?.baseAmount == 245)
        #expect(transaction?.category?.name == "Bills")
        #expect(stc.nextIndex == 1)
        #expect(stc.nextDueDate(calendar: calendar) == TestCalendar.day(2025, 4, 20))

        try RecurringBillsEngine.skipNext(stc, in: context)
        #expect(stc.nextIndex == 2)
        #expect(debit.transactions?.count == 1)
    }

    @Test("Notification action only pays the occurrence it was for")
    func notificationAction() {
        let stc = makeRule("STC", amount: 230, anchor: TestCalendar.day(2025, 3, 20))
        #expect(!RecurringBillsEngine.markPaidFromNotification(ruleID: stc.uuid.uuidString, occurrenceIndex: 3, in: context))
        #expect(RecurringBillsEngine.markPaidFromNotification(ruleID: stc.uuid.uuidString, occurrenceIndex: 0, in: context))
        #expect(!RecurringBillsEngine.markPaidFromNotification(ruleID: stc.uuid.uuidString, occurrenceIndex: 0, in: context))
        #expect(stc.nextIndex == 1)
    }

    @Test("Transfers move money between accounts")
    func recurringTransfer() throws {
        let loan = FinancialAccount(name: "Loan", accountType: .loanReceivable, openingBalance: -10_000, sortOrder: 2)
        context.insert(loan)
        loan.space = space
        let installment = makeRule("Installment", kind: .transfer, amount: 1_800, anchor: TestCalendar.day(2025, 3, 5))
        installment.transferToAccount = loan

        try RecurringBillsEngine.markNextPaid(installment, on: TestCalendar.noon(2025, 3, 5), in: context, calendar: calendar)
        #expect(debit.balance() == 3_200)
        #expect(loan.balance() == -8_200)
    }

    @Test("Reminders fire N days before at the chosen time, within the horizon")
    func reminders() {
        let stc = makeRule("STC", amount: 230, anchor: TestCalendar.day(2025, 3, 20), reminders: true)
        stc.reminderDaysBefore = 2
        stc.reminderHour = 9
        makeRule("Silent", amount: 10, anchor: TestCalendar.day(2025, 3, 21), reminders: false)

        let asOf = TestCalendar.noon(2025, 3, 15)
        let reminders = RecurringBillsEngine.reminders(for: [space], asOf: asOf, calendar: calendar, horizonDays: 60)
        // Mar 20 and Apr 20 are inside 60 days; May 20 is not.
        #expect(reminders.count == 2)
        #expect(reminders.first?.fireDate == calendar.date(byAdding: .hour, value: 9, to: TestCalendar.day(2025, 3, 18)))
        #expect(reminders.first?.title == "STC due in 2 days")
        #expect(reminders.first?.identifier == "\(BillReminderIDs.prefix)\(stc.uuid.uuidString)-0")

        // Once the reminder time has passed, that occurrence is no longer scheduled.
        let later = RecurringBillsEngine.reminders(for: [space], asOf: TestCalendar.noon(2025, 3, 18), calendar: calendar)
        #expect(later.first?.occurrenceIndex == 1)
    }

    @Test("Monthly equivalents")
    func monthlyEquivalent() {
        #expect(RecurringBillsEngine.monthlyEquivalent(of: makeRule("Yearly", amount: 1_200, frequency: .yearly, anchor: .now)) == 100)
        #expect(RecurringBillsEngine.monthlyEquivalent(of: makeRule("Weekly", amount: 100, frequency: .weekly, anchor: .now)) == .money("433.33"))
        #expect(RecurringBillsEngine.monthlyEquivalent(of: makeRule("Quarterly", amount: 300, interval: 3, anchor: .now)) == 100)
        #expect(RecurringBillsEngine.monthlyEquivalent(of: makeRule("USD", amount: 10, currency: "USD", anchor: .now)) == .money("37.5"))
    }
}
