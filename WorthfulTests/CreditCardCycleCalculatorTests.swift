import Foundation
import Testing
@testable import Worthful

@Suite("Credit card cycle calculator")
struct CreditCardCycleCalculatorTests {
    func calculator(closing: Int, due: Int) -> CreditCardCycleCalculator {
        CreditCardCycleCalculator(
            schedule: CreditCardSchedule(statementClosingDay: closing, paymentDueDay: due),
            calendar: TestCalendar.calendar
        )
    }

    // MARK: Statement periods

    @Test("Closing day 31 clamps to Feb 28; Mar 1 starts the next statement")
    func closing31February() {
        let calc = calculator(closing: 31, due: 25)
        let feb = calc.period(containing: TestCalendar.noon(2025, 2, 28))
        #expect(feb.start == TestCalendar.day(2025, 2, 1))
        #expect(feb.closingDate == TestCalendar.day(2025, 2, 28))
        #expect(feb.end == TestCalendar.day(2025, 3, 1))

        let mar = calc.period(containing: TestCalendar.noon(2025, 3, 1))
        #expect(mar.start == TestCalendar.day(2025, 3, 1))
        #expect(mar.closingDate == TestCalendar.day(2025, 3, 31))
    }

    @Test("Closing day 30 lands on Feb 29 in a leap year")
    func closing30LeapYear() {
        let calc = calculator(closing: 30, due: 20)
        let feb = calc.period(containing: TestCalendar.noon(2024, 2, 29))
        #expect(feb.start == TestCalendar.day(2024, 1, 31))
        #expect(feb.closingDate == TestCalendar.day(2024, 2, 29))

        let mar = calc.period(containing: TestCalendar.noon(2024, 3, 1))
        #expect(mar.start == TestCalendar.day(2024, 3, 1))
        #expect(mar.closingDate == TestCalendar.day(2024, 3, 30))
    }

    @Test("Closing day 31 in April closes on the 30th")
    func closing31April() {
        let period = calculator(closing: 31, due: 25).period(containing: TestCalendar.noon(2025, 4, 15))
        #expect(period.start == TestCalendar.day(2025, 4, 1))
        #expect(period.closingDate == TestCalendar.day(2025, 4, 30))
    }

    @Test("A charge on the closing day belongs to that statement")
    func closingDayIsInclusive() {
        let calc = calculator(closing: 20, due: 10)
        let onClose = calc.period(containing: TestCalendar.noon(2025, 2, 20))
        #expect(onClose.closingDate == TestCalendar.day(2025, 2, 20))
        let dayAfter = calc.period(containing: TestCalendar.noon(2025, 2, 21))
        #expect(dayAfter.closingDate == TestCalendar.day(2025, 3, 20))
    }

    // MARK: Due dates

    @Test("Due date falls in the following month when due day ≤ closing day")
    func dueNextMonth() {
        let calc = calculator(closing: 25, due: 5)
        #expect(calc.dueDate(forClosingDate: TestCalendar.day(2025, 1, 25)) == TestCalendar.day(2025, 2, 5))
        // December closing → January due date (year rollover).
        #expect(calc.dueDate(forClosingDate: TestCalendar.day(2025, 12, 25)) == TestCalendar.day(2026, 1, 5))
    }

    @Test("Due date in the same month when due day > closing day")
    func dueSameMonth() {
        let calc = calculator(closing: 5, due: 25)
        #expect(calc.dueDate(forClosingDate: TestCalendar.day(2025, 1, 5)) == TestCalendar.day(2025, 1, 25))
    }

    @Test("Due day 31 clamps in short months")
    func dueDayClamped() {
        let calc = calculator(closing: 20, due: 31)
        #expect(calc.dueDate(forClosingDate: TestCalendar.day(2025, 2, 20)) == TestCalendar.day(2025, 2, 28))
        #expect(calc.dueDate(forClosingDate: TestCalendar.day(2024, 2, 20)) == TestCalendar.day(2024, 2, 29))
    }

    // MARK: Billed vs unbilled

    let sampleActivities: [CardActivity] = [
        CardActivity(date: TestCalendar.noon(2025, 2, 15), amount: 500, kind: .charge),
        CardActivity(date: TestCalendar.noon(2025, 2, 20), amount: 200, kind: .charge), // closing day → billed
        CardActivity(date: TestCalendar.noon(2025, 2, 21), amount: 100, kind: .charge), // unbilled
        CardActivity(date: TestCalendar.noon(2025, 3, 1), amount: 300, kind: .credit),  // payment
        CardActivity(date: TestCalendar.noon(2025, 3, 5), amount: 50, kind: .charge),
        CardActivity(date: TestCalendar.noon(2025, 3, 15), amount: 999, kind: .charge)  // future → ignored
    ]

    @Test("Payments reduce billed first; open-cycle charges stay unbilled")
    func billedUnbilledSplit() {
        let split = calculator(closing: 20, due: 10).split(
            activities: sampleActivities, creditLimit: 5_000,
            asOf: TestCalendar.noon(2025, 3, 10), currencyCode: "SAR"
        )
        #expect(split.billed == 400)
        #expect(split.unbilled == 150)
        #expect(split.totalOwed == 550)
        #expect(split.creditBalance == 0)
        #expect(split.utilization == Decimal.money("0.11"))
        #expect(split.availableCredit == 4_450)
        #expect(split.openPeriod.start == TestCalendar.day(2025, 2, 21))
        #expect(split.lastStatement.closingDate == TestCalendar.day(2025, 2, 20))
        #expect(split.lastStatement.dueDate == TestCalendar.day(2025, 3, 10))
        #expect(split.daysUntilDue == 0)
        #expect(!split.isOverdue)
    }

    @Test("Unpaid billed balance after the due date is overdue")
    func overdue() {
        let split = calculator(closing: 20, due: 10).split(
            activities: sampleActivities, creditLimit: 5_000,
            asOf: TestCalendar.noon(2025, 3, 12), currencyCode: "SAR"
        )
        #expect(split.billed == 400)
        #expect(split.daysUntilDue == -2)
        #expect(split.isOverdue)
    }

    @Test("Overpayment clears billed, reduces unbilled, then becomes a credit balance")
    func overpayment() {
        let activities = [
            CardActivity(date: TestCalendar.noon(2025, 2, 15), amount: 700, kind: .charge),
            CardActivity(date: TestCalendar.noon(2025, 2, 25), amount: 150, kind: .charge),
            CardActivity(date: TestCalendar.noon(2025, 3, 1), amount: 1_000, kind: .credit)
        ]
        let split = calculator(closing: 20, due: 10).split(
            activities: activities, creditLimit: nil,
            asOf: TestCalendar.noon(2025, 3, 5), currencyCode: "SAR"
        )
        #expect(split.billed == 0)
        #expect(split.unbilled == 0)
        #expect(split.totalOwed == -150)
        #expect(split.creditBalance == 150)
        #expect(split.utilization == nil)
        #expect(!split.isOverdue)
    }
}
