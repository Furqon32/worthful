import Foundation

struct ContributionPoint: Hashable, Sendable {
    let date: Date
    /// Positive deposit, negative withdrawal.
    let amount: Decimal
}

enum GoalStatus: String, Hashable, Sendable {
    case completed
    case onTrack
    case behind
    /// Saving, but no target date to compare against.
    case noDeadline
    /// Nothing saved recently, so no finish date can be projected.
    case stalled

    var label: String {
        switch self {
        case .completed: "Completed"
        case .onTrack: "On track"
        case .behind: "Behind"
        case .noDeadline: "Saving"
        case .stalled: "No recent saving"
        }
    }
}

/// Projects when a goal will be reached from the recent saving rate.
struct GoalProjection: Hashable, Sendable {
    /// Average days per month (365.25 / 12).
    static let daysPerMonth = Decimal.money("30.4375")

    let remaining: Decimal
    /// Net saved per month over the lookback window.
    let averageMonthlyContribution: Decimal
    let projectedCompletion: Date?
    /// Per month needed from now to hit the target date.
    let requiredMonthly: Decimal?
    let status: GoalStatus

    static func compute(
        target: Decimal,
        current: Decimal,
        contributions: [ContributionPoint],
        targetDate: Date?,
        since: Date,
        asOf: Date,
        calendar: Calendar,
        currencyCode: String,
        lookbackMonths: Int = 3
    ) -> GoalProjection {
        let remaining = max(0, target - current)
        let today = calendar.startOfDay(for: asOf)

        // Average over the last `lookbackMonths`, or since the goal was created if that's more recent.
        let windowStart = calendar.date(byAdding: .month, value: -lookbackMonths, to: asOf) ?? asOf
        let monthsSpanned: Decimal
        if since <= windowStart {
            monthsSpanned = Decimal(lookbackMonths)
        } else {
            monthsSpanned = max(1, Decimal(calendar.days(from: since, to: asOf)) / daysPerMonth)
        }
        let windowTotal = MoneyMath.sum(contributions.filter { $0.date >= windowStart && $0.date <= asOf }.map(\.amount))
        let average = MoneyMath.round(windowTotal / monthsSpanned, currencyCode: currencyCode)

        var projected: Date?
        if remaining == 0 {
            projected = today
        } else if average > 0 {
            let days = MoneyMath.round(remaining / average * daysPerMonth, scale: 0, mode: .up)
            projected = calendar.addingDays(NSDecimalNumber(decimal: days).intValue, to: today)
        }

        var required: Decimal?
        if let targetDate, remaining > 0 {
            let monthsLeft = Decimal(calendar.days(from: today, to: targetDate)) / daysPerMonth
            required = monthsLeft >= 1
                ? MoneyMath.round(remaining / monthsLeft, currencyCode: currencyCode, mode: .up)
                : remaining
        }

        let status: GoalStatus
        if target > 0 && remaining == 0 {
            status = .completed
        } else if let targetDate {
            if let projected, projected <= calendar.startOfDay(for: targetDate) {
                status = .onTrack
            } else {
                status = .behind
            }
        } else {
            status = average > 0 ? .noDeadline : .stalled
        }

        return GoalProjection(
            remaining: remaining,
            averageMonthlyContribution: average,
            projectedCompletion: projected,
            requiredMonthly: required,
            status: status
        )
    }
}
