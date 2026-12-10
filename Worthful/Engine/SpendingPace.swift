import Foundation

struct ExpensePoint: Hashable, Sendable {
    let date: Date
    /// Positive, base currency.
    let amount: Decimal
}

struct DailySpendPoint: Identifiable, Hashable, Sendable {
    /// Start of the day.
    let day: Date
    /// Total spent from cycle start through the end of `day`.
    let cumulative: Decimal

    var id: Date { day }
}

enum PaceStatus: String, Hashable, Sendable {
    /// Spending at or below the time elapsed in the cycle.
    case onTrack
    /// Spending more than 10 points ahead of the time elapsed.
    case caution
    /// Spent more than the whole cycle budget.
    case over

    var label: String {
        switch self {
        case .onTrack: "On track"
        case .caution: "Spending fast"
        case .over: "Over budget"
        }
    }
}

/// Compares how much of the budget is gone with how much of the payday cycle is gone,
/// and builds the cumulative series for the trend chart.
struct SpendingPace: Hashable, Sendable {
    static let cautionMargin = Decimal.money("0.10")

    let totalDays: Int
    /// Days elapsed including today (1…totalDays).
    let elapsedDays: Int
    /// 0…1 (4 decimals).
    let elapsedFraction: Decimal
    /// Spent ÷ available (can exceed 1).
    let spentFraction: Decimal
    let spent: Decimal
    let available: Decimal
    /// Where spending "should" be by the end of today at an even pace.
    let budgetAtPace: Decimal
    /// Cycle total if the current daily average continues.
    let projectedTotal: Decimal
    let status: PaceStatus
    /// One point per day from cycle start through today.
    let actual: [DailySpendPoint]
    /// Even-pace line from day 1 to the last day of the cycle.
    let ideal: [DailySpendPoint]

    static func compute(
        cycle: PaydayCycle,
        calendar: Calendar,
        available: Decimal,
        expenses: [ExpensePoint],
        asOf: Date,
        currencyCode: String
    ) -> SpendingPace {
        let totalDays = max(1, calendar.days(from: cycle.start, to: cycle.end))
        let today = calendar.startOfDay(for: asOf)
        let tomorrow = calendar.addingDays(1, to: today)
        let elapsedDays = min(totalDays, max(1, calendar.days(from: cycle.start, to: today) + 1))

        let inCycle = expenses
            .filter { cycle.contains($0.date) && $0.date < tomorrow }
            .sorted { $0.date < $1.date }
        let spent = MoneyMath.sum(inCycle.map(\.amount))

        var actual: [DailySpendPoint] = []
        actual.reserveCapacity(elapsedDays)
        var running: Decimal = 0
        var index = 0
        for offset in 0..<elapsedDays {
            let day = calendar.addingDays(offset, to: cycle.start)
            let nextDay = calendar.addingDays(1, to: day)
            while index < inCycle.count && inCycle[index].date < nextDay {
                running += inCycle[index].amount
                index += 1
            }
            actual.append(DailySpendPoint(day: day, cumulative: running))
        }

        let positiveAvailable = max(0, available)
        let total = Decimal(totalDays)
        let lastDay = calendar.addingDays(totalDays - 1, to: cycle.start)
        let ideal = [
            DailySpendPoint(day: cycle.start, cumulative: MoneyMath.round(positiveAvailable / total, currencyCode: currencyCode)),
            DailySpendPoint(day: lastDay, cumulative: positiveAvailable)
        ]

        let elapsedFraction = MoneyMath.fraction(Decimal(elapsedDays), of: total)
        let spentFraction: Decimal = available > 0
            ? MoneyMath.fraction(spent, of: available)
            : (spent > 0 ? 1 : 0)

        let status: PaceStatus
        if available <= 0 {
            status = spent > 0 ? .over : .onTrack
        } else if spent > available {
            status = .over
        } else if spentFraction > elapsedFraction + cautionMargin {
            status = .caution
        } else {
            status = .onTrack
        }

        return SpendingPace(
            totalDays: totalDays,
            elapsedDays: elapsedDays,
            elapsedFraction: elapsedFraction,
            spentFraction: spentFraction,
            spent: spent,
            available: available,
            budgetAtPace: MoneyMath.round(positiveAvailable * Decimal(elapsedDays) / total, currencyCode: currencyCode),
            projectedTotal: MoneyMath.round(spent / Decimal(elapsedDays) * total, currencyCode: currencyCode),
            status: status,
            actual: actual,
            ideal: ideal
        )
    }
}
