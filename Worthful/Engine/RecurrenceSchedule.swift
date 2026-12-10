import Foundation

enum RecurrenceFrequency: String, Codable, CaseIterable, Identifiable, Sendable {
    case daily
    case weekly
    case monthly
    case yearly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .daily: "Daily"
        case .weekly: "Weekly"
        case .monthly: "Monthly"
        case .yearly: "Yearly"
        }
    }

    func unitName(plural: Bool) -> String {
        switch self {
        case .daily: plural ? "days" : "day"
        case .weekly: plural ? "weeks" : "week"
        case .monthly: plural ? "months" : "month"
        case .yearly: plural ? "years" : "year"
        }
    }

    func summary(interval: Int) -> String {
        switch (self, interval) {
        case (.daily, 1): "Every day"
        case (.weekly, 1): "Every week"
        case (.weekly, 2): "Every 2 weeks"
        case (.monthly, 1): "Every month"
        case (.monthly, 3): "Every quarter"
        case (.monthly, 6): "Every 6 months"
        case (.yearly, 1): "Every year"
        default: "Every \(interval) \(unitName(plural: interval != 1))"
        }
    }
}

/// What to do when an occurrence lands on one of the Space's weekend days.
enum WeekendAdjustment: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case previousWeekday
    case nextWeekday

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: "Keep the date"
        case .previousWeekday: "Move earlier"
        case .nextWeekday: "Move later"
        }
    }
}

/// Occurrence *n* is always computed from the anchor (never from the previous occurrence),
/// so a bill on the 31st goes Jan 31 → Feb 28 → Mar 31 without drifting to the 28th.
struct RecurrenceSchedule: Hashable, Sendable {
    /// Safety cap for loops over occurrences.
    static let iterationLimit = 10_000

    let frequency: RecurrenceFrequency
    let interval: Int
    /// Start of day of the first occurrence.
    let anchor: Date
    /// Inclusive; compared against the unadjusted occurrence.
    let endDate: Date?
    let weekendAdjustment: WeekendAdjustment
    let weekendWeekdays: Set<Int>
    let calendar: Calendar

    init(
        frequency: RecurrenceFrequency,
        interval: Int = 1,
        anchor: Date,
        endDate: Date? = nil,
        weekendAdjustment: WeekendAdjustment = .none,
        weekendWeekdays: Set<Int> = [1, 7],
        calendar: Calendar = .current
    ) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.anchor = calendar.startOfDay(for: anchor)
        self.endDate = endDate.map { calendar.startOfDay(for: $0) }
        self.weekendAdjustment = weekendAdjustment
        self.weekendWeekdays = weekendWeekdays
        self.calendar = calendar
    }

    private var anchorDay: Int { calendar.component(.day, from: anchor) }

    /// Occurrence before weekend adjustment (day clamped to short months).
    func unadjustedOccurrence(at index: Int) -> Date {
        let steps = index * interval
        switch frequency {
        case .daily:
            return calendar.addingDays(steps, to: anchor)
        case .weekly:
            return calendar.addingDays(steps * 7, to: anchor)
        case .monthly:
            return calendar.clampedDate(day: anchorDay, in: calendar.yearMonth(of: anchor).adding(months: steps))
        case .yearly:
            return calendar.clampedDate(day: anchorDay, in: calendar.yearMonth(of: anchor).adding(months: steps * 12))
        }
    }

    /// The due date of occurrence `index` (0-based), or `nil` once past `endDate`.
    func occurrence(at index: Int) -> Date? {
        guard index >= 0 else { return nil }
        let raw = unadjustedOccurrence(at: index)
        if let endDate, raw > endDate { return nil }
        return adjusted(raw)
    }

    func adjusted(_ date: Date) -> Date {
        guard weekendAdjustment != .none, weekendWeekdays.count < 7 else { return date }
        let step = weekendAdjustment == .previousWeekday ? -1 : 1
        var result = date
        var guardCount = 0
        while weekendWeekdays.contains(calendar.component(.weekday, from: result)), guardCount < 7 {
            result = calendar.addingDays(step, to: result)
            guardCount += 1
        }
        return result
    }

    /// Index of the first occurrence due on or after `date`'s day, or `nil` if the schedule has ended.
    func firstIndex(onOrAfter date: Date) -> Int? {
        let target = calendar.startOfDay(for: date)
        var index = 0
        while index < Self.iterationLimit {
            guard let due = occurrence(at: index) else { return nil }
            if due >= target { return index }
            index += 1
        }
        return nil
    }

    /// Due dates between two days (inclusive).
    func occurrences(from start: Date, through end: Date) -> [Date] {
        guard var index = firstIndex(onOrAfter: start) else { return [] }
        let last = calendar.startOfDay(for: end)
        var result: [Date] = []
        while result.count < Self.iterationLimit, let due = occurrence(at: index), due <= last {
            result.append(due)
            index += 1
        }
        return result
    }

    /// Human-readable rule, e.g. "Every month on day 31 (last day in shorter months)".
    var summary: String {
        var text = frequency.summary(interval: interval)
        switch frequency {
        case .monthly:
            text += " on day \(anchorDay)"
            if anchorDay > 28 { text += " (last day in shorter months)" }
        case .yearly:
            text += " on \(anchor.formatted(.dateTime.day().month(.wide)))"
        case .weekly:
            text += " on \(anchor.formatted(.dateTime.weekday(.wide)))"
        case .daily:
            break
        }
        return text
    }
}
