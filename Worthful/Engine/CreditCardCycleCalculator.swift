import Foundation

struct CreditCardSchedule: Hashable, Sendable {
    /// 1–31, clamped to the month's last day. Charges on the closing day belong to that statement.
    let statementClosingDay: Int
    /// 1–31, clamped. Due on the first such day strictly after the closing date.
    let paymentDueDay: Int

    init(statementClosingDay: Int, paymentDueDay: Int) {
        self.statementClosingDay = min(max(statementClosingDay, 1), 31)
        self.paymentDueDay = min(max(paymentDueDay, 1), 31)
    }
}

/// One billing cycle: `[start, end)` where `end` is the day after `closingDate`.
struct StatementPeriod: Hashable, Sendable {
    let start: Date
    let closingDate: Date
    let end: Date
    let dueDate: Date

    func contains(_ date: Date) -> Bool { date >= start && date < end }
}

struct CardActivity: Hashable, Sendable {
    enum Kind: String, Hashable, Sendable {
        /// Purchases, fees, cash advances: increase what you owe.
        case charge
        /// Payments, refunds: reduce what you owe.
        case credit
    }

    let date: Date
    /// Positive, in the card's (Space base) currency.
    let amount: Decimal
    let kind: Kind
}

struct CardBalanceSplit: Hashable, Sendable {
    /// Closed statement balance still awaiting payment.
    let billed: Decimal
    /// Charges in the current open cycle (net of any credits left after clearing `billed`).
    let unbilled: Decimal
    /// Everything owed right now (negative = card is in credit).
    let totalOwed: Decimal
    /// Positive when you've overpaid.
    let creditBalance: Decimal
    let creditLimit: Decimal?
    let availableCredit: Decimal?
    /// 0…1+ (4 decimals) of the limit in use.
    let utilization: Decimal?
    let lastStatement: StatementPeriod
    let openPeriod: StatementPeriod
    /// Days until the last statement's due date (negative when past).
    let daysUntilDue: Int
    let isOverdue: Bool
}

struct CreditCardCycleCalculator: Sendable {
    let schedule: CreditCardSchedule
    let calendar: Calendar

    init(schedule: CreditCardSchedule, calendar: Calendar = .current) {
        self.schedule = schedule
        self.calendar = calendar
    }

    func closingDate(in yearMonth: YearMonth) -> Date {
        calendar.clampedDate(day: schedule.statementClosingDay, in: yearMonth)
    }

    /// First `paymentDueDay` strictly after `closingDate` (clamped to short months).
    func dueDate(forClosingDate closingDate: Date) -> Date {
        let closingMonth = calendar.yearMonth(of: closingDate)
        let sameMonth = calendar.clampedDate(day: schedule.paymentDueDay, in: closingMonth)
        if sameMonth > calendar.startOfDay(for: closingDate) { return sameMonth }
        return calendar.clampedDate(day: schedule.paymentDueDay, in: closingMonth.adding(months: 1))
    }

    /// The statement period a transaction on `date` is billed in.
    func period(containing date: Date) -> StatementPeriod {
        let day = calendar.startOfDay(for: date)
        let month = calendar.yearMonth(of: day)
        let thisMonthClosing = closingDate(in: month)

        let closingMonth = day <= thisMonthClosing ? month : month.adding(months: 1)
        let closing = closingDate(in: closingMonth)
        let previousClosing = closingDate(in: closingMonth.adding(months: -1))

        return StatementPeriod(
            start: calendar.addingDays(1, to: previousClosing),
            closingDate: closing,
            end: calendar.addingDays(1, to: closing),
            dueDate: dueDate(forClosingDate: closing)
        )
    }

    func previousPeriod(before period: StatementPeriod) -> StatementPeriod {
        self.period(containing: calendar.addingDays(-1, to: period.start))
    }

    /// Splits card activity into billed (last closed statement, still unpaid) and unbilled
    /// (current open cycle). Credits posted in the open cycle pay down `billed` first.
    /// Activity dated after `asOf`'s day is ignored.
    func split(
        activities: [CardActivity],
        creditLimit: Decimal?,
        asOf: Date,
        currencyCode: String
    ) -> CardBalanceSplit {
        let openPeriod = period(containing: asOf)
        let lastStatement = previousPeriod(before: openPeriod)
        let today = calendar.startOfDay(for: asOf)
        let cutoff = calendar.addingDays(1, to: today)

        var balanceAtLastClose: Decimal = 0
        var chargesInOpen: Decimal = 0
        var creditsInOpen: Decimal = 0

        for activity in activities where activity.date < cutoff {
            if activity.date < openPeriod.start {
                balanceAtLastClose += activity.kind == .charge ? activity.amount : -activity.amount
            } else if activity.kind == .charge {
                chargesInOpen += activity.amount
            } else {
                creditsInOpen += activity.amount
            }
        }

        let totalOwed = balanceAtLastClose + chargesInOpen - creditsInOpen
        let billed = max(0, min(totalOwed, balanceAtLastClose - creditsInOpen))
        let unbilled = max(0, totalOwed - billed)
        let creditBalance = max(0, -totalOwed)
        let owedPositive = max(0, totalOwed)

        var utilization: Decimal?
        var available: Decimal?
        if let creditLimit, creditLimit > 0 {
            utilization = MoneyMath.fraction(owedPositive, of: creditLimit)
            available = MoneyMath.round(creditLimit - owedPositive, currencyCode: currencyCode)
        }

        let daysUntilDue = calendar.days(from: today, to: lastStatement.dueDate)

        return CardBalanceSplit(
            billed: MoneyMath.round(billed, currencyCode: currencyCode),
            unbilled: MoneyMath.round(unbilled, currencyCode: currencyCode),
            totalOwed: MoneyMath.round(totalOwed, currencyCode: currencyCode),
            creditBalance: MoneyMath.round(creditBalance, currencyCode: currencyCode),
            creditLimit: creditLimit,
            availableCredit: available,
            utilization: utilization,
            lastStatement: lastStatement,
            openPeriod: openPeriod,
            daysUntilDue: daysUntilDue,
            isOverdue: billed > 0 && daysUntilDue < 0
        )
    }
}
