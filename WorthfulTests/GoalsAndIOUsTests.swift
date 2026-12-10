import Foundation
import SwiftData
import Testing
@testable import Worthful

@Suite("Goal projection")
struct GoalProjectionTests {
    let calendar = TestCalendar.calendar
    let asOf = TestCalendar.noon(2025, 6, 15)

    /// 1,000 a month for the last three months.
    var steadySaving: [ContributionPoint] {
        [3, 4, 5].map { ContributionPoint(date: TestCalendar.noon(2025, $0, 15), amount: 1_000) }
    }

    func project(
        target: Decimal = 12_000,
        current: Decimal = 6_000,
        contributions: [ContributionPoint]? = nil,
        targetDate: Date?,
        since: Date = TestCalendar.day(2024, 6, 1)
    ) -> GoalProjection {
        GoalProjection.compute(target: target, current: current, contributions: contributions ?? steadySaving,
                               targetDate: targetDate, since: since, asOf: asOf, calendar: calendar, currencyCode: "SAR")
    }

    @Test("Projects the finish date from the 3-month saving rate")
    func onTrack() {
        let projection = project(targetDate: TestCalendar.day(2026, 6, 15))
        #expect(projection.averageMonthlyContribution == 1_000)
        #expect(projection.remaining == 6_000)
        // 6 months × 30.4375 days = 182.625 → 183 days after 15 Jun 2025.
        #expect(projection.projectedCompletion == TestCalendar.day(2025, 12, 15))
        #expect(projection.status == .onTrack)
        // 6,000 over 365 days (11.99 months), rounded up.
        #expect(projection.requiredMonthly == Decimal.money("500.35"))
    }

    @Test("Behind when the projection lands after the target date")
    func behind() {
        let projection = project(targetDate: TestCalendar.day(2025, 9, 15))
        #expect(projection.status == .behind)
        // 6,000 over 92 days (3.02 months) = 1,985.054… rounded up.
        #expect(projection.requiredMonthly == Decimal.money("1985.06"))
    }

    @Test("Withdrawals reduce the saving rate")
    func withdrawals() {
        let withWithdrawal = steadySaving + [ContributionPoint(date: TestCalendar.noon(2025, 6, 1), amount: -1_500)]
        let projection = project(contributions: withWithdrawal, targetDate: nil)
        #expect(projection.averageMonthlyContribution == 500)
        #expect(projection.status == .noDeadline)
    }

    @Test("No saving and no deadline means stalled; a reached target is completed")
    func stalledAndCompleted() {
        let stalled = project(contributions: [], targetDate: nil)
        #expect(stalled.status == .stalled)
        #expect(stalled.projectedCompletion == nil)

        let done = project(current: 12_500, targetDate: TestCalendar.day(2026, 1, 1))
        #expect(done.status == .completed)
        #expect(done.remaining == 0)
        #expect(done.requiredMonthly == nil)
    }

    @Test("A new goal averages over its own age, at least one month")
    func newGoal() {
        let projection = project(
            contributions: [ContributionPoint(date: TestCalendar.noon(2025, 6, 1), amount: 500)],
            targetDate: nil,
            since: TestCalendar.day(2025, 6, 1)
        )
        #expect(projection.averageMonthlyContribution == 500)
    }
}

@MainActor
@Suite("Goals and IOUs")
struct GoalsAndIOUsTests {
    let container: ModelContainer
    let context: ModelContext
    let space: Space
    let debit: FinancialAccount
    let savings: FinancialAccount
    let date = TestCalendar.noon(2025, 6, 15)

    init() throws {
        container = try ModelContainer(
            for: WorthfulModelContainer.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = container.mainContext
        space = Space(name: "Test", baseCurrencyCode: "SAR", paydayDay: 25)
        context.insert(space)

        debit = FinancialAccount(name: "Debit", accountType: .debitCard, openingBalance: 10_000, sortOrder: 0)
        context.insert(debit)
        debit.space = space

        savings = FinancialAccount(name: "Savings", accountType: .savings, openingBalance: 0, sortOrder: 1)
        context.insert(savings)
        savings.space = space
        try context.save()
    }

    func makeGoal(target: Decimal = 5_000, saved: Decimal = 0, linked: Bool = true) -> SavingsGoal {
        let goal = SavingsGoal(name: "Laptop", targetAmount: target, savedAmount: saved)
        context.insert(goal)
        goal.space = space
        goal.linkedAccount = linked ? savings : nil
        return goal
    }

    // MARK: Goals

    @Test("Deposit with an account moves real money into the linked account")
    func depositMovesMoney() throws {
        let goal = makeGoal(saved: 1_000)
        let contribution = try GoalsEngine.addContribution(to: goal, amount: .money("750.555"), date: date,
                                                           moveMoneyWith: debit, in: context)
        #expect(contribution.amount == .money("750.56"))
        #expect(goal.currentAmount == .money("1750.56"))
        #expect(debit.balance() == .money("9249.44"))
        #expect(savings.balance() == .money("750.56"))
        #expect(contribution.transaction?.kind == .transfer)
    }

    @Test("Withdrawal reverses the transfer direction; deleting removes the transfer")
    func withdrawalAndDelete() throws {
        let goal = makeGoal()
        try GoalsEngine.addContribution(to: goal, amount: 2_000, date: date, moveMoneyWith: debit, in: context)
        let withdrawal = try GoalsEngine.addContribution(to: goal, amount: -500, date: date, moveMoneyWith: debit, in: context)
        #expect(goal.currentAmount == 1_500)
        #expect(savings.balance() == 1_500)
        #expect(debit.balance() == 8_500)

        try GoalsEngine.delete(withdrawal, in: context)
        #expect(goal.currentAmount == 2_000)
        #expect(savings.balance() == 2_000)
        #expect(debit.balance() == 8_000)
    }

    @Test("Without moving money, only the goal changes")
    func trackingOnly() throws {
        let goal = makeGoal(linked: false)
        let contribution = try GoalsEngine.addContribution(to: goal, amount: 300, date: date, moveMoneyWith: debit, in: context)
        #expect(contribution.transaction == nil)
        #expect(debit.balance() == 10_000)
        #expect(goal.currentAmount == 300)
    }

    @Test("Completion date is set and cleared as the goal crosses its target")
    func completion() throws {
        let goal = makeGoal(target: 1_000, saved: 600)
        let contribution = try GoalsEngine.addContribution(to: goal, amount: 400, date: date, in: context)
        #expect(goal.isCompleted)
        #expect(goal.completedAt != nil)

        try GoalsEngine.delete(contribution, in: context)
        #expect(!goal.isCompleted)
        #expect(goal.completedAt == nil)
        #expect(goal.progress == .money("0.6"))
    }

    // MARK: IOUs

    @Test("Lending moves money out as a transfer, not spending")
    func lend() throws {
        let iou = try IOUEngine.create(person: " Omar ", direction: .lent, amount: 1_500, date: date,
                                       moneyAccount: debit, settleBy: nil, note: "Rent help", in: space, context: context)
        #expect(iou.name == "Lent to Omar")
        #expect(iou.counterpartyName == "Omar")
        #expect(iou.balance() == 1_500)
        #expect(debit.balance() == 8_500)
        #expect(space.netWorth(asOf: date) == 10_000) // lending doesn't change net worth
        #expect((space.transactions ?? []).allSatisfy { $0.kind == .transfer })
        #expect(IOUEngine.availableActivities(for: iou).first == .repaymentReceived)
    }

    @Test("Repayments bring the balance to zero and history keeps a running balance")
    func repayments() throws {
        let iou = try IOUEngine.create(person: "Omar", direction: .lent, amount: 1_500, date: date,
                                       moneyAccount: debit, settleBy: nil, note: "", in: space, context: context)
        try IOUEngine.record(.repaymentReceived, amount: 1_000, on: iou, moneyAccount: debit,
                             date: TestCalendar.noon(2025, 7, 1), in: context)
        try IOUEngine.record(.lendMore, amount: 200, on: iou, moneyAccount: debit,
                             date: TestCalendar.noon(2025, 7, 10), in: context)
        try IOUEngine.record(.repaymentReceived, amount: 700, on: iou, moneyAccount: debit,
                             date: TestCalendar.noon(2025, 8, 1), in: context)

        #expect(iou.balance() == 0)
        #expect(debit.balance() == 10_000)
        let history = IOUEngine.history(of: iou)
        #expect(history.map(\.change) == [1_500, -1_000, 200, -700])
        #expect(history.map(\.balanceAfter) == [1_500, 500, 700, 0])
        #expect(history[1].title == "Repayment from Omar")
    }

    @Test("Borrowing without moving money starts with a negative opening balance")
    func borrowExistingDebt() throws {
        let iou = try IOUEngine.create(person: "Sara", direction: .borrowed, amount: 800, date: date,
                                       moneyAccount: nil, settleBy: TestCalendar.day(2025, 6, 1), note: "",
                                       in: space, context: context)
        #expect(iou.name == "Borrowed from Sara")
        #expect(iou.balance() == -800)
        #expect(debit.balance() == 10_000)
        #expect(IOUEngine.history(of: iou).first?.title == "Starting balance")

        try IOUEngine.record(.repaymentMade, amount: 300, on: iou, moneyAccount: debit, date: date, in: context)
        #expect(iou.balance() == -500)
        #expect(debit.balance() == 9_700)

        let summary = IOUEngine.summary(in: space, asOf: date, calendar: TestCalendar.calendar)
        #expect(summary.youOwe == 500)
        #expect(summary.owedToYou == 0)
        #expect(summary.overdueCount == 1) // settle-by 1 Jun has passed
        #expect(summary.openCount == 1)
    }
}
