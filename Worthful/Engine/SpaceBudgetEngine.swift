import Foundation
import SwiftData

struct SpaceBudgetSnapshot: Sendable {
    let cycle: PaydayCycle
    let cycleLastDay: Date
    let currencyCode: String
    let totalDays: Int
    let daysRemaining: Int
    let spentInCycle: Decimal
    let incomeInCycle: Decimal
    let categories: [CategoryBudgetStatus]
    let safeToSpend: SafeToSpendResult
    let pace: SpendingPace
    /// Unposted expense bills due before next payday, reserved from safe-to-spend.
    let committedBills: Decimal
}

/// Glues the SwiftData models to `PaydayCycleCalculator` + `BudgetMath`.
@MainActor
enum SpaceBudgetEngine {
    /// - Parameter committedUpcoming: amount to reserve for bills before next payday.
    ///   `nil` (default) computes it from the Space's recurring rules.
    static func snapshot(
        for space: Space,
        asOf date: Date = .now,
        committedUpcoming: Decimal? = nil,
        calendar: Calendar = .current
    ) -> SpaceBudgetSnapshot {
        let code = space.baseCurrencyCode
        let calculator = space.paydayCalculator(calendar: calendar)
        let cycle = calculator.cycle(containing: date)
        let committed = committedUpcoming
            ?? RecurringBillsEngine.committedUpcoming(in: space, cycle: cycle, asOf: date, calendar: calendar)
        let previous = calculator.previousCycle(before: cycle)
        let today = calendar.startOfDay(for: date)
        let tomorrow = calendar.addingDays(1, to: today)

        let all = space.transactions ?? []
        let expensesThisCycle = all.filter { $0.kind == .expense && cycle.contains($0.date) }
        let expensesPreviousCycle = all.filter { $0.kind == .expense && previous.contains($0.date) }
        let incomeThisCycle = all.filter { $0.kind == .income && cycle.contains($0.date) }

        var statuses: [CategoryBudgetStatus] = []
        for category in space.activeExpenseCategories {
            let id = category.persistentModelID
            let spent = MoneyMath.sum(expensesThisCycle.filter { $0.category?.persistentModelID == id }.map(\.baseAmount))
            let previousSpent = MoneyMath.sum(expensesPreviousCycle.filter { $0.category?.persistentModelID == id }.map(\.baseAmount))
            statuses.append(CategoryBudgetStatus(
                id: category.uuid,
                name: category.name,
                symbolName: category.symbolName,
                colorHex: category.colorHex,
                budget: category.budgetPerCycle,
                rollover: BudgetMath.rollover(budget: category.budgetPerCycle, spent: previousSpent, policy: category.rolloverPolicy),
                spent: spent
            ))
        }

        let cycleBudget = MoneyMath.sum(statuses.map(\.budget))
        let rollover = MoneyMath.sum(statuses.map(\.rollover))
        let spentBeforeToday = MoneyMath.sum(expensesThisCycle.filter { $0.date < today }.map(\.baseAmount))
        let spentToday = MoneyMath.sum(expensesThisCycle.filter { $0.date >= today && $0.date < tomorrow }.map(\.baseAmount))
        let daysRemaining = calculator.daysRemaining(in: cycle, from: date)

        let safe = BudgetMath.safeToSpend(
            cycleBudget: cycleBudget,
            rollover: rollover,
            committedUpcoming: committed,
            spentBeforeToday: spentBeforeToday,
            spentToday: spentToday,
            daysRemainingIncludingToday: daysRemaining,
            currencyCode: code
        )

        let pace = SpendingPace.compute(
            cycle: cycle,
            calendar: calendar,
            // Bills are part of the category budgets, so the pace compares against the full budget.
            available: cycleBudget + rollover,
            expenses: expensesThisCycle.map { ExpensePoint(date: $0.date, amount: $0.baseAmount) },
            asOf: date,
            currencyCode: code
        )

        return SpaceBudgetSnapshot(
            cycle: cycle,
            cycleLastDay: calculator.lastDay(of: cycle),
            currencyCode: code,
            totalDays: calculator.totalDays(in: cycle),
            daysRemaining: daysRemaining,
            spentInCycle: MoneyMath.sum(expensesThisCycle.map(\.baseAmount)),
            incomeInCycle: MoneyMath.sum(incomeThisCycle.map(\.baseAmount)),
            categories: statuses,
            safeToSpend: safe,
            pace: pace,
            committedBills: committed
        )
    }
}
