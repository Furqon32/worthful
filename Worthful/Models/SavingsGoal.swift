import Foundation
import SwiftData

@Model
final class SavingsGoal {
    var uuid: UUID = UUID()
    var name: String = ""
    var symbolName: String = "target"
    var colorHex: String = "#0A84FF"
    var targetAmount: Decimal = 0
    /// Amount already saved before contributions were tracked (starting balance).
    var savedAmount: Decimal = 0
    var targetDate: Date? = nil
    var isArchived: Bool = false
    var completedAt: Date? = nil
    var createdAt: Date = Date.now

    var space: Space?
    /// Optional account where this goal's money lives; contributions can move money into it.
    var linkedAccount: FinancialAccount?

    @Relationship(deleteRule: .cascade, inverse: \GoalContribution.goal)
    var contributions: [GoalContribution]? = []

    init(
        name: String,
        targetAmount: Decimal,
        savedAmount: Decimal = 0,
        targetDate: Date? = nil,
        symbolName: String = "target",
        colorHex: String = "#0A84FF"
    ) {
        self.name = name
        self.targetAmount = targetAmount
        self.savedAmount = savedAmount
        self.targetDate = targetDate
        self.symbolName = symbolName
        self.colorHex = colorHex
        self.createdAt = .now
    }
}

/// A deposit (positive) or withdrawal (negative) toward a goal, in the Space's base currency.
@Model
final class GoalContribution {
    var uuid: UUID = UUID()
    var amount: Decimal = 0
    var date: Date = Date.now
    var note: String = ""
    var createdAt: Date = Date.now

    var goal: SavingsGoal?
    /// The transfer recorded when the contribution also moved money between accounts.
    var transaction: Transaction?

    init(amount: Decimal, date: Date, note: String = "") {
        self.amount = amount
        self.date = date
        self.note = note
        self.createdAt = .now
    }
}

extension SavingsGoal {
    var contributionsTotal: Decimal {
        MoneyMath.sum((contributions ?? []).map(\.amount))
    }

    /// Starting amount + all contributions.
    var currentAmount: Decimal { savedAmount + contributionsTotal }

    var remainingAmount: Decimal { max(0, targetAmount - currentAmount) }

    /// 0…1 (4 decimals).
    var progress: Decimal {
        min(1, max(0, MoneyMath.fraction(currentAmount, of: targetAmount)))
    }

    var isCompleted: Bool { targetAmount > 0 && currentAmount >= targetAmount }

    var sortedContributions: [GoalContribution] {
        (contributions ?? []).sorted { $0.date > $1.date }
    }

    var baseCurrencyCode: String { space?.baseCurrencyCode ?? "USD" }

    /// Amount to set aside per month to hit `targetDate` (whole remaining amount if the date has passed).
    func monthlyContributionNeeded(asOf date: Date = .now, calendar: Calendar = .current, currencyCode: String) -> Decimal? {
        guard let targetDate else { return nil }
        let months = calendar.dateComponents([.month], from: calendar.startOfDay(for: date), to: targetDate).month ?? 0
        guard months > 0 else { return remainingAmount }
        return MoneyMath.round(remainingAmount / Decimal(months), currencyCode: currencyCode, mode: .up)
    }

    func projection(asOf date: Date = .now, calendar: Calendar = .current) -> GoalProjection {
        GoalProjection.compute(
            target: targetAmount,
            current: currentAmount,
            contributions: (contributions ?? []).map { ContributionPoint(date: $0.date, amount: $0.amount) },
            targetDate: targetDate,
            since: createdAt,
            asOf: date,
            calendar: calendar,
            currencyCode: baseCurrencyCode
        )
    }
}
