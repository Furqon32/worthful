import Foundation
import SwiftData

enum NetWorthRange: String, CaseIterable, Identifiable, Sendable {
    case month = "1M"
    case quarter = "3M"
    case year = "1Y"
    case all = "All"

    var id: String { rawValue }

    /// Earliest date shown, or nil for everything.
    func startDate(endingAt end: Date, calendar: Calendar) -> Date? {
        switch self {
        case .month: calendar.date(byAdding: .month, value: -1, to: end)
        case .quarter: calendar.date(byAdding: .month, value: -3, to: end)
        case .year: calendar.date(byAdding: .year, value: -1, to: end)
        case .all: nil
        }
    }
}

struct NetWorthPoint: Hashable, Identifiable, Sendable {
    let date: Date
    let netWorth: Decimal
    let assets: Decimal
    let liabilities: Decimal
    let investments: Decimal

    var id: Date { date }
}

struct NetWorthChange: Hashable, Sendable {
    let amount: Decimal
    /// Fraction (0.05 = 5%), nil when the starting value is 0 or negative.
    let fraction: Decimal?
    let since: Date
}

struct NetWorthLine: Hashable, Identifiable {
    let id: String
    let name: String
    let systemImage: String
    let amount: Decimal
}

struct NetWorthGroup: Hashable, Identifiable {
    let id: String
    let title: String
    let systemImage: String
    let total: Decimal
    let lines: [NetWorthLine]
}

struct NetWorthBreakdown: Hashable {
    let assets: Decimal
    let liabilities: Decimal
    let investments: Decimal
    let assetGroups: [NetWorthGroup]
    let liabilityGroups: [NetWorthGroup]
    let investmentGroups: [NetWorthGroup]

    var netWorth: Decimal { assets + liabilities + investments }
}

@MainActor
enum NetWorthEngine {
    static func breakdown(for space: Space, asOf date: Date = .now) -> NetWorthBreakdown {
        let code = space.baseCurrencyCode
        let balances: [(FinancialAccount, Decimal)] = space.activeAccounts.map { ($0, $0.balance(upTo: date)) }

        func groups(_ items: [(FinancialAccount, Decimal)]) -> [NetWorthGroup] {
            let byType = Dictionary(grouping: items, by: { $0.0.accountType })
            return AccountType.allCases.compactMap { type in
                guard let entries = byType[type], !entries.isEmpty else { return nil }
                let lines = entries
                    .sorted { abs($0.1) > abs($1.1) }
                    .map { NetWorthLine(id: $0.0.uuid.uuidString, name: $0.0.name, systemImage: type.systemImage, amount: $0.1) }
                return NetWorthGroup(id: type.rawValue, title: type.displayName, systemImage: type.systemImage,
                                     total: MoneyMath.sum(lines.map(\.amount)), lines: lines)
            }
        }

        let positive = balances.filter { $0.1 > 0 }
        let negative = balances.filter { $0.1 < 0 }

        let holdings = space.holdings ?? []
        let byClass = Dictionary(grouping: holdings, by: \.assetClass)
        let investmentGroups: [NetWorthGroup] = AssetClass.allCases.compactMap { assetClass in
            guard let items = byClass[assetClass], !items.isEmpty else { return nil }
            let lines = items
                .map { NetWorthLine(id: $0.uuid.uuidString, name: $0.name, systemImage: assetClass.systemImage,
                                    amount: $0.marketValue(currencyCode: code)) }
                .sorted { $0.amount > $1.amount }
            return NetWorthGroup(id: assetClass.rawValue, title: assetClass.displayName, systemImage: assetClass.systemImage,
                                 total: MoneyMath.sum(lines.map(\.amount)), lines: lines)
        }

        return NetWorthBreakdown(
            assets: MoneyMath.sum(positive.map(\.1)),
            liabilities: MoneyMath.sum(negative.map(\.1)),
            investments: MoneyMath.sum(investmentGroups.map(\.total)),
            assetGroups: groups(positive),
            liabilityGroups: groups(negative),
            investmentGroups: investmentGroups
        )
    }

    /// Creates or updates the snapshot for `date`'s day. One snapshot per Space per day.
    @discardableResult
    static func recordSnapshot(
        for space: Space,
        on date: Date = .now,
        in context: ModelContext,
        calendar: Calendar = .current
    ) -> NetWorthSnapshot {
        let day = calendar.startOfDay(for: date)
        let breakdown = breakdown(for: space, asOf: date)
        let existing = (space.netWorthSnapshots ?? []).first { calendar.isDate($0.date, inSameDayAs: day) }

        let snapshot: NetWorthSnapshot
        if let existing {
            snapshot = existing
            snapshot.assets = breakdown.assets
            snapshot.liabilities = breakdown.liabilities
            snapshot.investments = breakdown.investments
            snapshot.netWorth = breakdown.netWorth
            snapshot.currencyCode = space.baseCurrencyCode
            snapshot.updatedAt = .now
        } else {
            snapshot = NetWorthSnapshot(date: day, assets: breakdown.assets, liabilities: breakdown.liabilities,
                                        investments: breakdown.investments, currencyCode: space.baseCurrencyCode)
            context.insert(snapshot)
            snapshot.space = space
        }
        return snapshot
    }

    /// Records today's snapshot for every Space.
    static func recordSnapshots(in context: ModelContext, now: Date = .now, calendar: Calendar = .current) {
        let spaces = (try? context.fetch(FetchDescriptor<Space>())) ?? []
        for space in spaces {
            recordSnapshot(for: space, on: now, in: context, calendar: calendar)
        }
        try? context.save()
    }

    /// Snapshot points inside `range`, oldest first, ending with a live point for `now`.
    static func series(
        for space: Space,
        range: NetWorthRange,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [NetWorthPoint] {
        let today = calendar.startOfDay(for: now)
        let start = range.startDate(endingAt: today, calendar: calendar)
        var points = (space.netWorthSnapshots ?? [])
            .filter { snapshot in
                !calendar.isDate(snapshot.date, inSameDayAs: today) && start.map { snapshot.date >= $0 } ?? true
            }
            .sorted { $0.date < $1.date }
            .map { NetWorthPoint(date: $0.date, netWorth: $0.netWorth, assets: $0.assets,
                                 liabilities: $0.liabilities, investments: $0.investments) }

        let live = breakdown(for: space, asOf: now)
        points.append(NetWorthPoint(date: today, netWorth: live.netWorth, assets: live.assets,
                                    liabilities: live.liabilities, investments: live.investments))
        return points
    }

    /// Change from the first to the last point of a series.
    static func change(in points: [NetWorthPoint], currencyCode: String) -> NetWorthChange? {
        guard let first = points.first, let last = points.last, points.count > 1 else { return nil }
        let amount = MoneyMath.round(last.netWorth - first.netWorth, currencyCode: currencyCode)
        let fraction: Decimal? = first.netWorth > 0 ? MoneyMath.fraction(amount, of: first.netWorth) : nil
        return NetWorthChange(amount: amount, fraction: fraction, since: first.date)
    }
}
