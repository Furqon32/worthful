import Foundation
import Testing
@testable import Worthful

@Suite("Payday cycle calculator")
struct PaydayCycleCalculatorTests {
    let calendar = TestCalendar.calendar

    func calculator(payday: Int, shift: Bool = false, weekend: Set<Int> = [1, 7]) -> PaydayCycleCalculator {
        PaydayCycleCalculator(
            schedule: PaydaySchedule(payday: payday, shiftsWeekendToPreviousWeekday: shift, weekendWeekdays: weekend),
            calendar: calendar
        )
    }

    // MARK: Short months & leap years

    @Test("Payday 31 clamps to Feb 28 in a common year")
    func payday31InFebruaryCommonYear() {
        let calc = calculator(payday: 31)
        #expect(calc.payday(year: 2025, month: 2) == TestCalendar.day(2025, 2, 28))

        let cycle = calc.cycle(containing: TestCalendar.noon(2025, 2, 10))
        #expect(cycle.start == TestCalendar.day(2025, 1, 31))
        #expect(cycle.end == TestCalendar.day(2025, 2, 28))
        #expect(calc.totalDays(in: cycle) == 28)
    }

    @Test("Payday 31 clamps to Feb 29 in a leap year")
    func payday31InFebruaryLeapYear() {
        let calc = calculator(payday: 31)
        #expect(calc.payday(year: 2024, month: 2) == TestCalendar.day(2024, 2, 29))

        let beforeLeapDay = calc.cycle(containing: TestCalendar.noon(2024, 2, 28))
        #expect(beforeLeapDay.start == TestCalendar.day(2024, 1, 31))
        #expect(beforeLeapDay.end == TestCalendar.day(2024, 2, 29))
        #expect(calc.totalDays(in: beforeLeapDay) == 29)

        let onLeapDay = calc.cycle(containing: TestCalendar.noon(2024, 2, 29))
        #expect(onLeapDay.start == TestCalendar.day(2024, 2, 29))
        #expect(onLeapDay.end == TestCalendar.day(2024, 3, 31))
    }

    @Test("Payday 31 clamps to Apr 30 and payday 30 clamps to Feb 28")
    func thirtyDayMonths() {
        #expect(calculator(payday: 31).payday(year: 2025, month: 4) == TestCalendar.day(2025, 4, 30))

        let calc = calculator(payday: 30)
        let cycle = calc.cycle(containing: TestCalendar.noon(2025, 3, 15))
        #expect(cycle.start == TestCalendar.day(2025, 2, 28))
        #expect(cycle.end == TestCalendar.day(2025, 3, 30))
    }

    @Test("Cycle crosses the year boundary")
    func yearBoundary() {
        let cycle = calculator(payday: 25).cycle(containing: TestCalendar.noon(2025, 1, 3))
        #expect(cycle.start == TestCalendar.day(2024, 12, 25))
        #expect(cycle.end == TestCalendar.day(2025, 1, 25))
    }

    // MARK: Weekend shifting

    @Test("Saturday/Sunday payday moves back to Friday")
    func weekendShiftSaturdaySunday() {
        let calc = calculator(payday: 25, shift: true)
        // 25 Jan 2025 is a Saturday, 25 May 2025 is a Sunday.
        #expect(calc.payday(year: 2025, month: 1) == TestCalendar.day(2025, 1, 24))
        #expect(calc.payday(year: 2025, month: 5) == TestCalendar.day(2025, 5, 23))
        // Without the toggle nothing moves.
        #expect(calculator(payday: 25).payday(year: 2025, month: 1) == TestCalendar.day(2025, 1, 25))
    }

    @Test("Friday/Saturday weekend (Saudi Arabia) moves Friday payday to Thursday")
    func weekendShiftFridaySaturday() {
        let calc = calculator(payday: 25, shift: true, weekend: [6, 7])
        // 25 Apr 2025 is a Friday → Thursday 24th. 25 May 2025 is a Sunday → a working day, unchanged.
        #expect(calc.payday(year: 2025, month: 4) == TestCalendar.day(2025, 4, 24))
        #expect(calc.payday(year: 2025, month: 5) == TestCalendar.day(2025, 5, 25))
    }

    @Test("Shifted payday can cross into the previous month")
    func shiftCrossesMonthBoundary() {
        let calc = calculator(payday: 1, shift: true)
        // 1 Feb 2025 (Sat) → 31 Jan; 1 Mar 2025 (Sat) → 28 Feb.
        #expect(calc.payday(year: 2025, month: 2) == TestCalendar.day(2025, 1, 31))

        let janCycle = calc.cycle(containing: TestCalendar.noon(2025, 1, 30))
        #expect(janCycle.start == TestCalendar.day(2025, 1, 1))
        #expect(janCycle.end == TestCalendar.day(2025, 1, 31))

        let febCycle = calc.cycle(containing: TestCalendar.noon(2025, 1, 31))
        #expect(febCycle.start == TestCalendar.day(2025, 1, 31))
        #expect(febCycle.end == TestCalendar.day(2025, 2, 28))
    }

    @Test("Shift + clamp combined: payday 31 in Aug 2025 (Sunday) → Fri 29th")
    func shiftAfterClamp() {
        let calc = calculator(payday: 31, shift: true)
        #expect(calc.payday(year: 2025, month: 8) == TestCalendar.day(2025, 8, 29))
        // Nov 2025 has 30 days; 30 Nov 2025 is a Sunday → Fri 28th.
        #expect(calc.payday(year: 2025, month: 11) == TestCalendar.day(2025, 11, 28))
    }

    // MARK: Navigation & days remaining

    @Test("Next / previous cycles are contiguous")
    func contiguousCycles() {
        let calc = calculator(payday: 31, shift: true)
        let cycle = calc.cycle(containing: TestCalendar.noon(2024, 2, 10))
        #expect(calc.nextCycle(after: cycle).start == cycle.end)
        #expect(calc.previousCycle(before: cycle).end == cycle.start)
    }

    @Test("Days remaining counts today and stops at next payday")
    func daysRemaining() {
        let calc = calculator(payday: 31)
        let cycle = calc.cycle(containing: TestCalendar.noon(2025, 2, 20))
        #expect(calc.daysRemaining(in: cycle, from: TestCalendar.noon(2025, 2, 20)) == 8)
        #expect(calc.daysRemaining(in: cycle, from: TestCalendar.noon(2025, 2, 27)) == 1)
        #expect(calc.daysRemaining(in: cycle, from: TestCalendar.noon(2025, 3, 5)) == 0)
        #expect(calc.lastDay(of: cycle) == TestCalendar.day(2025, 2, 27))
    }
}

@Suite("Budget math")
struct BudgetMathTests {
    @Test("Daily safe-to-spend excludes today's spending from the pool")
    func dailyAllowance() {
        let result = BudgetMath.safeToSpend(
            cycleBudget: 3_000, spentBeforeToday: 1_000, spentToday: 50,
            daysRemainingIncludingToday: 10, currencyCode: "SAR"
        )
        #expect(result.dailyAllowance == 200)
        #expect(result.remainingToday == 150)
        #expect(result.remainingInCycle == 1_950)
        #expect(!result.isOverspent)
    }

    @Test("Allowance rounds DOWN to each currency's minor units")
    func currencyRounding() {
        func daily(_ code: String) -> Decimal {
            BudgetMath.safeToSpend(cycleBudget: 1_000, spentBeforeToday: 0, spentToday: 0,
                                   daysRemainingIncludingToday: 3, currencyCode: code).dailyAllowance
        }
        #expect(daily("SAR") == .money("333.33"))
        #expect(daily("JPY") == 333)
        #expect(daily("KWD") == .money("333.333"))
    }

    @Test("Rollover and committed bills change the pool")
    func rolloverAndCommitted() {
        let result = BudgetMath.safeToSpend(
            cycleBudget: 2_000, rollover: 300, committedUpcoming: 500,
            spentBeforeToday: 0, spentToday: 0, daysRemainingIncludingToday: 18, currencyCode: "USD"
        )
        #expect(result.availableAtStartOfToday == 1_800)
        #expect(result.dailyAllowance == 100)
    }

    @Test("Overspending gives zero allowance and negative remaining")
    func overspent() {
        let result = BudgetMath.safeToSpend(
            cycleBudget: 100, spentBeforeToday: 150, spentToday: 10,
            daysRemainingIncludingToday: 5, currencyCode: "SAR"
        )
        #expect(result.dailyAllowance == 0)
        #expect(result.remainingToday == -10)
        #expect(result.remainingInCycle == -60)
        #expect(result.isOverspent)
    }

    @Test("Zero days remaining doesn't divide by zero")
    func zeroDays() {
        let result = BudgetMath.safeToSpend(cycleBudget: 500, spentBeforeToday: 0, spentToday: 0,
                                            daysRemainingIncludingToday: 0, currencyCode: "SAR")
        #expect(result.dailyAllowance == 500)
        #expect(result.daysRemaining == 0)
    }

    @Test("Rollover policies")
    func rolloverPolicies() {
        #expect(BudgetMath.rollover(budget: 500, spent: 450, policy: .surplusOnly) == 50)
        #expect(BudgetMath.rollover(budget: 500, spent: 600, policy: .surplusOnly) == 0)
        #expect(BudgetMath.rollover(budget: 500, spent: 600, policy: .surplusAndDeficit) == -100)
        #expect(BudgetMath.rollover(budget: 500, spent: 100, policy: .none) == 0)
    }
}

@Suite("Money math")
struct MoneyMathTests {
    @Test("Half-up rounding per currency")
    func rounding() {
        #expect(MoneyMath.round(.money("2.345"), currencyCode: "SAR") == .money("2.35"))
        #expect(MoneyMath.round(.money("2.5"), currencyCode: "JPY") == 3)
        #expect(MoneyMath.round(.money("1.23456"), currencyCode: "BHD") == .money("1.235"))
    }

    @Test("FX conversion rounds to the base currency")
    func conversion() {
        #expect(MoneyMath.convertToBase(.money("49.99"), rate: .money("3.75"), baseCurrencyCode: "SAR") == .money("187.46"))
        #expect(MoneyMath.convertToBase(.money("10"), rate: .money("0.2667"), baseCurrencyCode: "USD") == .money("2.67"))
    }

    @Test("Decimal string map round-trips exactly")
    func decimalMap() {
        let map: [String: Decimal] = ["USD": .money("3.75"), "EUR": .money("4.0512")]
        #expect(DecimalStringMap.decode(DecimalStringMap.encode(map)) == map)
    }
}
