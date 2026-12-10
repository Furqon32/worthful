import Foundation

/// A normalized (year, month) pair. `YearMonth(year: 2025, month: 13)` becomes January 2026.
struct YearMonth: Hashable, Sendable, Comparable {
    let year: Int
    let month: Int

    init(year: Int, month: Int) {
        let total = year * 12 + (month - 1)
        let normalizedYear = total >= 0 ? total / 12 : (total - 11) / 12
        self.year = normalizedYear
        self.month = total - normalizedYear * 12 + 1
    }

    func adding(months: Int) -> YearMonth {
        YearMonth(year: year, month: month + months)
    }

    static func < (lhs: YearMonth, rhs: YearMonth) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}

extension Calendar {
    func yearMonth(of date: Date) -> YearMonth {
        let components = dateComponents([.year, .month], from: date)
        return YearMonth(year: components.year ?? 1970, month: components.month ?? 1)
    }

    func firstDay(of yearMonth: YearMonth) -> Date {
        date(from: DateComponents(year: yearMonth.year, month: yearMonth.month, day: 1))
            ?? Date(timeIntervalSince1970: 0)
    }

    func numberOfDays(in yearMonth: YearMonth) -> Int {
        range(of: .day, in: .month, for: firstDay(of: yearMonth))?.count ?? 28
    }

    /// Start of `day` in the given month, clamped to the month's last day
    /// (day 31 → Feb 28/29, Apr 30, …).
    func clampedDate(day: Int, in yearMonth: YearMonth) -> Date {
        let safeDay = Swift.min(Swift.max(day, 1), numberOfDays(in: yearMonth))
        return date(from: DateComponents(year: yearMonth.year, month: yearMonth.month, day: safeDay))
            ?? firstDay(of: yearMonth)
    }

    /// Whole calendar days between the start-of-day of two dates (DST safe).
    func days(from start: Date, to end: Date) -> Int {
        dateComponents([.day], from: startOfDay(for: start), to: startOfDay(for: end)).day ?? 0
    }

    func addingDays(_ days: Int, to date: Date) -> Date {
        self.date(byAdding: .day, value: days, to: date) ?? date.addingTimeInterval(TimeInterval(days * 86_400))
    }
}
