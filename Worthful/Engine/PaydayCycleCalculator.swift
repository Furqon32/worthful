import Foundation

struct PaydaySchedule: Hashable, Sendable {
    /// 1–31. Clamped to the last day of short months (31 → Feb 28/29, Apr 30).
    let payday: Int
    /// If payday lands on a weekend day, move it back to the previous working day.
    let shiftsWeekendToPreviousWeekday: Bool
    /// `Calendar` weekday numbers (1 = Sunday … 7 = Saturday).
    let weekendWeekdays: Set<Int>

    init(payday: Int, shiftsWeekendToPreviousWeekday: Bool = false, weekendWeekdays: Set<Int> = [1, 7]) {
        self.payday = min(max(payday, 1), 31)
        self.shiftsWeekendToPreviousWeekday = shiftsWeekendToPreviousWeekday
        self.weekendWeekdays = weekendWeekdays
    }
}

/// A payday-to-payday window: `[start, end)`. `start` is the start of payday;
/// `end` is the start of the next payday.
struct PaydayCycle: Hashable, Sendable {
    let start: Date
    let end: Date

    func contains(_ date: Date) -> Bool { date >= start && date < end }

    var dateInterval: DateInterval { DateInterval(start: start, end: end) }
}

struct PaydayCycleCalculator: Sendable {
    let schedule: PaydaySchedule
    let calendar: Calendar

    init(schedule: PaydaySchedule, calendar: Calendar = .current) {
        self.schedule = schedule
        self.calendar = calendar
    }

    /// Effective payday for a month (clamped, then optionally shifted off the weekend).
    /// A shift can move payday into the previous month (e.g. payday 1 on a Saturday → the 31st/30th before).
    func payday(in yearMonth: YearMonth) -> Date {
        var date = calendar.clampedDate(day: schedule.payday, in: yearMonth)
        guard schedule.shiftsWeekendToPreviousWeekday, schedule.weekendWeekdays.count < 7 else { return date }
        var guardCount = 0
        while schedule.weekendWeekdays.contains(calendar.component(.weekday, from: date)), guardCount < 7 {
            date = calendar.addingDays(-1, to: date)
            guardCount += 1
        }
        return date
    }

    func payday(year: Int, month: Int) -> Date {
        payday(in: YearMonth(year: year, month: month))
    }

    /// The cycle that contains `date`.
    ///
    /// Builds paydays for the surrounding five months and picks the bracketing pair. Effective
    /// paydays are strictly increasing (clamping and ≤6-day weekend shifts never reorder them),
    /// so this is correct even when a shifted payday crosses into the previous month.
    func cycle(containing date: Date) -> PaydayCycle {
        let anchor = calendar.yearMonth(of: date)
        let paydays = (-2...2).map { payday(in: anchor.adding(months: $0)) }
        for index in 0..<(paydays.count - 1) where paydays[index] <= date && date < paydays[index + 1] {
            return PaydayCycle(start: paydays[index], end: paydays[index + 1])
        }
        // Unreachable for real calendars; kept so the function is total.
        return PaydayCycle(start: paydays[1], end: paydays[2])
    }

    func nextCycle(after cycle: PaydayCycle) -> PaydayCycle {
        self.cycle(containing: cycle.end)
    }

    func previousCycle(before cycle: PaydayCycle) -> PaydayCycle {
        self.cycle(containing: calendar.addingDays(-1, to: cycle.start))
    }

    /// Number of calendar days in the cycle.
    func totalDays(in cycle: PaydayCycle) -> Int {
        calendar.days(from: cycle.start, to: cycle.end)
    }

    /// Days left including the day of `date` (0 once the cycle has ended).
    func daysRemaining(in cycle: PaydayCycle, from date: Date) -> Int {
        let from = max(calendar.startOfDay(for: date), cycle.start)
        return max(0, calendar.days(from: from, to: cycle.end))
    }

    /// Last calendar day that belongs to the cycle (the day before next payday).
    func lastDay(of cycle: PaydayCycle) -> Date {
        calendar.addingDays(-1, to: cycle.end)
    }
}

// MARK: - Budget math

struct SafeToSpendResult: Hashable, Sendable {
    /// Budget + rollover − committed bills − spending before today.
    let availableAtStartOfToday: Decimal
    /// Even share of `availableAtStartOfToday` across the remaining days (rounded down).
    let dailyAllowance: Decimal
    /// Daily allowance minus what was already spent today (negative = over today's allowance).
    let remainingToday: Decimal
    /// What's left for the rest of the cycle after today's spending.
    let remainingInCycle: Decimal
    let daysRemaining: Int

    var isOverspent: Bool { remainingInCycle < 0 }
}

struct CategoryBudgetStatus: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let symbolName: String
    let colorHex: String
    let budget: Decimal
    let rollover: Decimal
    let spent: Decimal

    var available: Decimal { budget + rollover }
    var remaining: Decimal { available - spent }
    /// Fraction of `available` used (can exceed 1 when overspent).
    var progress: Decimal { MoneyMath.fraction(spent, of: available) }
    var isOverBudget: Bool { spent > available }
}

enum BudgetMath {
    /// Dynamic daily allowance. Spending before today reduces the pool; today's spending is
    /// subtracted from today's allowance, so the number stays stable throughout the day.
    static func safeToSpend(
        cycleBudget: Decimal,
        rollover: Decimal = 0,
        committedUpcoming: Decimal = 0,
        spentBeforeToday: Decimal,
        spentToday: Decimal,
        daysRemainingIncludingToday: Int,
        currencyCode: String
    ) -> SafeToSpendResult {
        let available = cycleBudget + rollover - committedUpcoming - spentBeforeToday
        let days = max(1, daysRemainingIncludingToday)
        let daily = available > 0
            ? MoneyMath.round(available / Decimal(days), currencyCode: currencyCode, mode: .down)
            : 0
        return SafeToSpendResult(
            availableAtStartOfToday: MoneyMath.round(available, currencyCode: currencyCode),
            dailyAllowance: daily,
            remainingToday: MoneyMath.round(daily - spentToday, currencyCode: currencyCode),
            remainingInCycle: MoneyMath.round(available - spentToday, currencyCode: currencyCode),
            daysRemaining: max(0, daysRemainingIncludingToday)
        )
    }

    /// Amount carried into the next cycle from the previous one (one cycle deep, not compounding).
    static func rollover(budget: Decimal, spent: Decimal, policy: RolloverPolicy) -> Decimal {
        let leftover = budget - spent
        switch policy {
        case .none: return 0
        case .surplusOnly: return max(0, leftover)
        case .surplusAndDeficit: return leftover
        }
    }
}
