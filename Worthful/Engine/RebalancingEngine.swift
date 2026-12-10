import Foundation

enum RebalanceMode: String, CaseIterable, Identifiable, Sendable {
    /// Only put new money into underweight classes; never sell.
    case buyOnly
    /// Buy and sell so every class lands exactly on target.
    case full

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .buyOnly: "New Money Only"
        case .full: "Buy & Sell"
        }
    }
}

/// A holding's value as input to the planner (base currency).
struct HoldingValue: Hashable, Sendable {
    let id: String
    let name: String
    let assetClass: AssetClass
    let value: Decimal
    let unitPrice: Decimal
}

struct HoldingTrade: Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    /// + buy, − sell.
    let amount: Decimal
    /// Approximate units at the current price (4 decimals), nil without a price.
    let units: Decimal?
}

struct AllocationRow: Hashable, Identifiable, Sendable {
    let assetClass: AssetClass
    let currentValue: Decimal
    /// 0–100, two decimals.
    let currentPercent: Decimal
    let targetPercent: Decimal
    let targetValue: Decimal
    /// + buy, − sell.
    let trade: Decimal
    let afterValue: Decimal
    let afterPercent: Decimal
    let holdingTrades: [HoldingTrade]

    var id: AssetClass { assetClass }
    /// Percentage points over (+) or under (−) target.
    var drift: Decimal { currentPercent - targetPercent }

    func isOutsideBand(_ band: Decimal) -> Bool { abs(drift) > band }
}

struct RebalancePlan: Hashable, Sendable {
    let mode: RebalanceMode
    let rows: [AllocationRow]
    let currentTotal: Decimal
    let newCash: Decimal
    let band: Decimal
    /// Sum of the targets as entered (should be 100).
    let targetsTotal: Decimal

    var totalAfter: Decimal { currentTotal + newCash }
    var hasTargets: Bool { targetsTotal > 0 }
    var targetsAddUp: Bool { targetsTotal == 100 }
    var totalBuys: Decimal { MoneyMath.sum(rows.map(\.trade).filter { $0 > 0 }) }
    var totalSells: Decimal { MoneyMath.sum(rows.map(\.trade).filter { $0 < 0 }) }
    var maxDrift: Decimal { rows.map { abs($0.drift) }.max() ?? 0 }
    var needsRebalancing: Bool { hasTargets && rows.contains { $0.isOutsideBand(band) } }
    var hasTrades: Bool { rows.contains { $0.trade != 0 } }
}

/// Pure allocation math (no SwiftData), so it is easy to test.
enum RebalancingEngine {
    static func holdingValues(_ holdings: [AssetHolding], currencyCode: String) -> [HoldingValue] {
        holdings.map {
            HoldingValue(id: $0.uuid.uuidString, name: $0.name, assetClass: $0.assetClass,
                         value: $0.marketValue(currencyCode: currencyCode), unitPrice: $0.currentUnitPrice)
        }
    }

    /// Scales targets so they add up to 100 (drops zero/negative entries).
    static func normalizedTargets(_ targets: [AssetClass: Decimal]) -> [AssetClass: Decimal] {
        let positive = targets.filter { $0.value > 0 }
        let total = MoneyMath.sum(positive.values)
        guard total > 0 else { return [:] }
        if total == 100 { return positive }
        return positive.mapValues { $0 * 100 / total }
    }

    static func plan(
        holdings: [HoldingValue],
        targets: [AssetClass: Decimal],
        newCash: Decimal = 0,
        mode: RebalanceMode,
        band: Decimal = 5,
        currencyCode: String
    ) -> RebalancePlan {
        let cash = max(0, MoneyMath.round(newCash, currencyCode: currencyCode))
        let targetsTotal = MoneyMath.sum(targets.values.filter { $0 > 0 })
        let normalized = normalizedTargets(targets)

        let byClass = Dictionary(grouping: holdings, by: \.assetClass)
        let current: [AssetClass: Decimal] = byClass.mapValues { MoneyMath.sum($0.map(\.value)) }
        let classes = AssetClass.allCases.filter { normalized[$0] != nil || (current[$0] ?? 0) != 0 || byClass[$0] != nil }

        let total = MoneyMath.sum(current.values)
        let after = total + cash

        // Raw (unrounded) trades per class.
        var rawTrades: [AssetClass: Decimal] = [:]
        if !normalized.isEmpty {
            switch mode {
            case .full:
                for assetClass in classes {
                    let target = after * (normalized[assetClass] ?? 0) / 100
                    rawTrades[assetClass] = target - (current[assetClass] ?? 0)
                }
            case .buyOnly where cash > 0:
                var deficits: [AssetClass: Decimal] = [:]
                for assetClass in classes {
                    let target = after * (normalized[assetClass] ?? 0) / 100
                    deficits[assetClass] = max(0, target - (current[assetClass] ?? 0))
                }
                let totalDeficit = MoneyMath.sum(deficits.values)
                for assetClass in classes {
                    rawTrades[assetClass] = totalDeficit > 0
                        ? cash * (deficits[assetClass] ?? 0) / totalDeficit
                        : cash * (normalized[assetClass] ?? 0) / 100
                }
            case .buyOnly:
                break
            }
        }

        let trades = roundPreservingTotal(rawTrades, keys: classes, total: normalized.isEmpty || (mode == .buyOnly && cash == 0) ? 0 : cash,
                                          currencyCode: currencyCode)

        let rows: [AllocationRow] = classes.map { assetClass in
            let value = current[assetClass] ?? 0
            let trade = trades[assetClass] ?? 0
            let targetPercent = MoneyMath.round(normalized[assetClass] ?? 0, scale: 2)
            let afterValue = value + trade
            return AllocationRow(
                assetClass: assetClass,
                currentValue: value,
                currentPercent: percent(value, of: total),
                targetPercent: targetPercent,
                targetValue: MoneyMath.round(after * (normalized[assetClass] ?? 0) / 100, currencyCode: currencyCode),
                trade: trade,
                afterValue: afterValue,
                afterPercent: percent(afterValue, of: after),
                holdingTrades: splitTrade(trade, across: byClass[assetClass] ?? [], currencyCode: currencyCode)
            )
        }

        return RebalancePlan(mode: mode, rows: rows, currentTotal: total, newCash: cash,
                             band: band, targetsTotal: targetsTotal)
    }

    /// 0–100 with two decimals.
    static func percent(_ part: Decimal, of whole: Decimal) -> Decimal {
        guard whole > 0 else { return 0 }
        return MoneyMath.round(part * 100 / whole, scale: 2)
    }

    /// Rounds each value to the currency, then puts the rounding residual on the largest trade
    /// so the trades still add up to `total` exactly.
    static func roundPreservingTotal<Key: Hashable>(
        _ raw: [Key: Decimal],
        keys: [Key],
        total: Decimal,
        currencyCode: String
    ) -> [Key: Decimal] {
        var rounded = raw.mapValues { MoneyMath.round($0, currencyCode: currencyCode) }
        let residual = total - MoneyMath.sum(rounded.values)
        if residual != 0, let largest = keys.filter({ rounded[$0] != nil }).max(by: { abs(rounded[$0] ?? 0) < abs(rounded[$1] ?? 0) }) {
            rounded[largest, default: 0] += residual
        }
        return rounded
    }

    /// Splits a class-level trade across its holdings in proportion to their value.
    static func splitTrade(_ trade: Decimal, across holdings: [HoldingValue], currencyCode: String) -> [HoldingTrade] {
        guard trade != 0, !holdings.isEmpty else { return [] }
        let totalValue = MoneyMath.sum(holdings.map(\.value))
        var raw: [String: Decimal] = [:]
        for holding in holdings {
            raw[holding.id] = totalValue > 0
                ? trade * holding.value / totalValue
                : trade / Decimal(holdings.count)
        }
        let ids = holdings.map(\.id)
        let amounts = roundPreservingTotal(raw, keys: ids, total: trade, currencyCode: currencyCode)
        return holdings.compactMap { holding in
            guard let amount = amounts[holding.id], amount != 0 else { return nil }
            let units = holding.unitPrice > 0 ? MoneyMath.round(amount / holding.unitPrice, scale: 4) : nil
            return HoldingTrade(id: holding.id, name: holding.name, amount: amount, units: units)
        }
        .sorted { abs($0.amount) > abs($1.amount) }
    }

    /// Current mix as whole-number targets adding to 100 (largest remainder), for "use current mix".
    static func currentMixTargets(_ holdings: [HoldingValue]) -> [AssetClass: Decimal] {
        let byClass = Dictionary(grouping: holdings, by: \.assetClass).mapValues { MoneyMath.sum($0.map(\.value)) }
        let total = MoneyMath.sum(byClass.values)
        guard total > 0 else { return [:] }
        let exact = byClass.filter { $0.value > 0 }.mapValues { $0 * 100 / total }
        return largestRemainder(exact).mapValues { Decimal($0) }
    }

    /// Whole-number percentages that add up to exactly 100, closest to `exact` (largest-remainder method).
    static func largestRemainder(_ exact: [AssetClass: Decimal]) -> [AssetClass: Int] {
        let classes = AssetClass.allCases.filter { exact[$0] != nil }
        guard !classes.isEmpty else { return [:] }
        var whole: [AssetClass: Int] = [:]
        var remainders: [AssetClass: Decimal] = [:]
        for assetClass in classes {
            let value = exact[assetClass] ?? 0
            let floored = MoneyMath.round(value, scale: 0, mode: .down)
            whole[assetClass] = NSDecimalNumber(decimal: floored).intValue
            remainders[assetClass] = value - floored
        }
        var remaining = 100 - whole.values.reduce(0, +)
        // Stable order: biggest remainder first, ties in AssetClass order.
        let order = classes.enumerated()
            .sorted { lhs, rhs in
                let left = remainders[lhs.element] ?? 0
                let right = remainders[rhs.element] ?? 0
                return left != right ? left > right : lhs.offset < rhs.offset
            }
            .map(\.element)
        var index = 0
        while remaining > 0 {
            whole[order[index % order.count], default: 0] += 1
            remaining -= 1
            index += 1
        }
        return whole
    }
}
