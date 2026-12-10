import Foundation
import SwiftData
import Testing
@testable import Worthful

@Suite("Rebalancing")
struct RebalancingTests {
    func value(_ name: String, _ assetClass: AssetClass, _ amount: Decimal, price: Decimal = 0) -> HoldingValue {
        HoldingValue(id: name, name: name, assetClass: assetClass, value: amount, unitPrice: price)
    }

    var portfolio: [HoldingValue] {
        [
            value("VOO", .stocks, 4_000, price: 100),
            value("QQQ", .stocks, 2_000, price: 50),
            value("Gold", .gold, 2_000),
            value("Sukuk", .funds, 2_000)
        ]
    }

    let targets: [AssetClass: Decimal] = [.stocks: 50, .gold: 25, .funds: 25]

    func row(_ plan: RebalancePlan, _ assetClass: AssetClass) -> AllocationRow? {
        plan.rows.first { $0.assetClass == assetClass }
    }

    @Test("Buy & sell lands every class on target")
    func fullRebalance() throws {
        let plan = RebalancingEngine.plan(holdings: portfolio, targets: targets, mode: .full, band: 5, currencyCode: "SAR")
        #expect(row(plan, .stocks)?.trade == -1_000)
        #expect(row(plan, .gold)?.trade == 500)
        #expect(row(plan, .funds)?.trade == 500)
        #expect(row(plan, .stocks)?.drift == 10)
        #expect(plan.needsRebalancing)
        #expect(plan.rows.allSatisfy { $0.afterPercent == $0.targetPercent })

        // The stocks sale is split by value across the two funds, still adding up exactly.
        let stockTrades = try #require(row(plan, .stocks)?.holdingTrades)
        #expect(stockTrades.map(\.amount) == [.money("-666.67"), .money("-333.33")])
        #expect(stockTrades.first?.units == Decimal.money("-6.6667"))
        #expect(MoneyMath.sum(stockTrades.map(\.amount)) == -1_000)
    }

    @Test("New money only buys underweight classes and never sells")
    func buyOnly() {
        let plan = RebalancingEngine.plan(holdings: portfolio, targets: targets, newCash: 1_000, mode: .buyOnly, currencyCode: "SAR")
        #expect(row(plan, .stocks)?.trade == 0)
        #expect(row(plan, .gold)?.trade == 500)
        #expect(row(plan, .funds)?.trade == 500)
        #expect(plan.totalBuys == 1_000)
        #expect(plan.totalSells == 0)
        #expect(plan.totalAfter == 11_000)
    }

    @Test("Without new money, buy-only suggests nothing but still reports drift")
    func buyOnlyNoCash() {
        let plan = RebalancingEngine.plan(holdings: portfolio, targets: targets, mode: .buyOnly, currencyCode: "SAR")
        #expect(!plan.hasTrades)
        #expect(plan.needsRebalancing)
        #expect(plan.maxDrift == 10)
    }

    @Test("Rounding residual keeps buys equal to the cash (2 and 0 decimal currencies)")
    func roundingResidual() {
        let equal = [value("A", .stocks, 1_000), value("B", .gold, 1_000), value("C", .funds, 1_000)]
        let thirds: [AssetClass: Decimal] = [.stocks: 1, .gold: 1, .funds: 1]

        let sar = RebalancingEngine.plan(holdings: equal, targets: thirds, newCash: 100, mode: .buyOnly, currencyCode: "SAR")
        #expect(sar.totalBuys == 100)
        #expect(sar.rows.map(\.trade).sorted() == [.money("33.33"), .money("33.33"), .money("33.34")])
        #expect(!sar.targetsAddUp) // entered as 1/1/1, scaled to 100

        let jpy = RebalancingEngine.plan(holdings: equal, targets: thirds, newCash: 1_000, mode: .buyOnly, currencyCode: "JPY")
        #expect(jpy.rows.map(\.trade).sorted() == [333, 333, 334])
    }

    @Test("A class held with no target is sold off in buy & sell mode")
    func untargetedClass() {
        let holdings = [value("BTC", .crypto, 1_000), value("VOO", .stocks, 1_000)]
        let plan = RebalancingEngine.plan(holdings: holdings, targets: [.stocks: 100], mode: .full, currencyCode: "SAR")
        #expect(row(plan, .crypto)?.trade == -1_000)
        #expect(row(plan, .crypto)?.targetPercent == 0)
        #expect(row(plan, .stocks)?.trade == 1_000)
    }

    @Test("Small drift inside the tolerance band doesn't flag rebalancing")
    func withinBand() {
        let holdings = [value("S", .stocks, 5_400), value("G", .gold, 2_300), value("F", .funds, 2_300)]
        let plan = RebalancingEngine.plan(holdings: holdings, targets: targets, mode: .full, band: 5, currencyCode: "SAR")
        #expect(plan.maxDrift == 4)
        #expect(!plan.needsRebalancing)
    }

    @Test("No targets means no plan")
    func noTargets() {
        let plan = RebalancingEngine.plan(holdings: portfolio, targets: [:], newCash: 500, mode: .full, currencyCode: "SAR")
        #expect(!plan.hasTargets)
        #expect(!plan.hasTrades)
    }

    @Test("Whole-number targets always add up to 100")
    func largestRemainder() {
        let mix = RebalancingEngine.currentMixTargets([value("A", .stocks, 1), value("B", .gold, 1), value("C", .funds, 1)])
        #expect(mix == [.stocks: 34, .gold: 33, .funds: 33])
        let scaled = RebalancingEngine.largestRemainder([.stocks: .money("62.5"), .gold: .money("37.5")])
        #expect(scaled.values.reduce(0, +) == 100)
    }
}

@MainActor
@Suite("Net worth")
struct NetWorthEngineTests {
    let container: ModelContainer
    let context: ModelContext
    let space: Space
    let calendar = TestCalendar.calendar
    let now = TestCalendar.noon(2025, 6, 15)

    init() throws {
        container = try ModelContainer(
            for: WorthfulModelContainer.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = container.mainContext
        space = Space(name: "Test", baseCurrencyCode: "SAR")
        context.insert(space)

        func account(_ name: String, _ type: AccountType, _ opening: Decimal, archived: Bool = false) {
            let account = FinancialAccount(name: name, accountType: type, openingBalance: opening,
                                           openingBalanceDate: TestCalendar.day(2025, 1, 1))
            context.insert(account)
            account.space = space
            account.isArchived = archived
        }
        account("Debit", .debitCard, 5_000)
        account("Card", .creditCard, -1_200)
        account("Lent to Omar", .loanReceivable, 300)
        account("Old Wallet", .cashWallet, 999, archived: true)

        let holding = AssetHolding(name: "VOO", assetClass: .stocks, quantity: 2, averageUnitCost: 900, currentUnitPrice: 1_000)
        context.insert(holding)
        holding.space = space
        try context.save()
    }

    func addSnapshot(_ date: Date, netWorth: Decimal) {
        let snapshot = NetWorthSnapshot(date: date, assets: netWorth, liabilities: 0, investments: 0, currencyCode: "SAR")
        context.insert(snapshot)
        snapshot.space = space
    }

    @Test("Breakdown splits assets, liabilities and investments; archived accounts are left out")
    func breakdown() {
        let breakdown = NetWorthEngine.breakdown(for: space, asOf: now)
        #expect(breakdown.assets == 5_300)
        #expect(breakdown.liabilities == -1_200)
        #expect(breakdown.investments == 2_000)
        #expect(breakdown.netWorth == 6_100)
        #expect(breakdown.netWorth == space.netWorth(asOf: now))
        #expect(breakdown.assetGroups.map(\.title) == ["Debit Card", "Loan / Receivable"])
        #expect(breakdown.investmentGroups.first?.total == 2_000)
    }

    @Test("One snapshot per day: recording again updates it")
    func snapshotUpsert() throws {
        NetWorthEngine.recordSnapshot(for: space, on: now, in: context, calendar: calendar)
        let holding = try #require(space.holdings?.first)
        holding.currentUnitPrice = 1_100
        let snapshot = NetWorthEngine.recordSnapshot(for: space, on: calendar.date(byAdding: .hour, value: 6, to: now) ?? now,
                                                     in: context, calendar: calendar)
        #expect(space.netWorthSnapshots?.count == 1)
        #expect(snapshot.netWorth == 6_300)
        #expect(snapshot.investments == 2_200)
        #expect(snapshot.date == TestCalendar.day(2025, 6, 15))
    }

    @Test("Series covers the range and ends with today's live value")
    func seriesAndChange() throws {
        addSnapshot(TestCalendar.day(2025, 1, 1), netWorth: 4_000)
        addSnapshot(TestCalendar.day(2025, 5, 20), netWorth: 5_000)
        addSnapshot(TestCalendar.day(2025, 6, 5), netWorth: 5_500)
        addSnapshot(TestCalendar.day(2025, 6, 15), netWorth: 1) // stale same-day snapshot is replaced by the live value

        let month = NetWorthEngine.series(for: space, range: .month, now: now, calendar: calendar)
        #expect(month.map(\.netWorth) == [5_000, 5_500, 6_100])
        let change = try #require(NetWorthEngine.change(in: month, currencyCode: "SAR"))
        #expect(change.amount == 1_100)
        #expect(change.fraction == Decimal.money("0.22"))
        #expect(change.since == TestCalendar.day(2025, 5, 20))

        let all = NetWorthEngine.series(for: space, range: .all, now: now, calendar: calendar)
        #expect(all.first?.netWorth == 4_000)
        #expect(all.count == 4)
    }

    @Test("No change is reported from a single point")
    func singlePoint() {
        let points = NetWorthEngine.series(for: space, range: .year, now: now, calendar: calendar)
        #expect(points.count == 1)
        #expect(NetWorthEngine.change(in: points, currencyCode: "SAR") == nil)
    }
}
