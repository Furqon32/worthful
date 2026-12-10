import Foundation
import Testing
@testable import Worthful

@Suite("Spending pace")
struct SpendingPaceTests {
    let calendar = TestCalendar.calendar
    /// 30-day cycle: 1 Apr 2025 → 1 May 2025.
    let cycle = PaydayCycle(start: TestCalendar.day(2025, 4, 1), end: TestCalendar.day(2025, 5, 1))

    func pace(spent amounts: [(day: Int, amount: Decimal)], asOfDay: Int, available: Decimal = 3_000) -> SpendingPace {
        SpendingPace.compute(
            cycle: cycle,
            calendar: calendar,
            available: available,
            expenses: amounts.map { ExpensePoint(date: TestCalendar.noon(2025, 4, $0.day), amount: $0.amount) },
            asOf: TestCalendar.noon(2025, 4, asOfDay),
            currencyCode: "SAR"
        )
    }

    @Test("Spending in line with time is on track")
    func onTrack() {
        let result = pace(spent: [(2, 400), (9, 600)], asOfDay: 10)
        #expect(result.totalDays == 30)
        #expect(result.elapsedDays == 10)
        #expect(result.elapsedFraction == .money("0.3333"))
        #expect(result.spentFraction == .money("0.3333"))
        #expect(result.status == .onTrack)
        #expect(result.projectedTotal == 3_000)
        #expect(result.budgetAtPace == 1_000)
    }

    @Test("Spending more than 10 points ahead of time is a caution")
    func caution() {
        let result = pace(spent: [(5, 1_500)], asOfDay: 10)
        #expect(result.spentFraction == .money("0.5"))
        #expect(result.status == .caution)
        #expect(result.projectedTotal == 4_500)
    }

    @Test("Spending past the budget is over")
    func over() {
        #expect(pace(spent: [(3, 3_100)], asOfDay: 10).status == .over)
        #expect(pace(spent: [(3, 10)], asOfDay: 10, available: 0).status == .over)
        #expect(pace(spent: [], asOfDay: 10, available: 0).status == .onTrack)
    }

    @Test("Daily cumulative series covers each day through today")
    func cumulativeSeries() {
        let result = pace(spent: [(1, 100), (3, 50), (3, 25), (12, 999)], asOfDay: 4)
        #expect(result.actual.count == 4)
        #expect(result.actual.map(\.cumulative) == [100, 100, 175, 175])
        #expect(result.actual.first?.day == TestCalendar.day(2025, 4, 1))
        #expect(result.spent == 175) // day-12 expense is in the future
    }

    @Test("Even-pace line runs from day one to the last day")
    func idealLine() {
        let result = pace(spent: [], asOfDay: 1)
        #expect(result.ideal.count == 2)
        #expect(result.ideal.first?.cumulative == 100)
        #expect(result.ideal.last?.day == TestCalendar.day(2025, 4, 30))
        #expect(result.ideal.last?.cumulative == 3_000)
    }

    @Test("Dates past the cycle clamp to the last day")
    func clampsAfterCycle() {
        let result = SpendingPace.compute(
            cycle: cycle, calendar: calendar, available: 3_000, expenses: [],
            asOf: TestCalendar.noon(2025, 5, 10), currencyCode: "SAR"
        )
        #expect(result.elapsedDays == 30)
        #expect(result.elapsedFraction == 1)
    }
}
