import Foundation
import SwiftData

/// An isolated ledger (e.g. "Personal", "Side Hustle") with its own base currency,
/// payday cycle, accounts, categories, holdings and goals.
///
/// CloudKit rules followed by every model: all stored properties have defaults or are optional,
/// to-many relationships are optional arrays, each relationship declares its inverse once,
/// and there is no `@Attribute(.unique)`.
@Model
final class Space {
    var uuid: UUID = UUID()
    var name: String = ""
    var symbolName: String = "person.crop.circle"
    /// ISO 4217 code. All account balances in this Space are kept in this currency.
    var baseCurrencyCode: String = "USD"
    var sortOrder: Int = 0
    var createdAt: Date = Date.now

    // MARK: Payday cycle
    /// Day of month salary arrives (1–31, clamped to short months).
    var paydayDay: Int = 25
    /// Move payday back to the previous working day when it lands on a weekend.
    var shiftsPaydayOffWeekend: Bool = false
    /// `Calendar` weekday numbers (1 = Sunday … 7 = Saturday). Saudi Arabia: [6, 7].
    var weekendWeekdays: [Int] = [1, 7]

    // MARK: Stored maps (see `DecimalStringMap`)
    /// Units of base currency per 1 unit of foreign currency, e.g. "USD=3.75".
    var exchangeRatesRaw: String = ""
    /// Target allocation percentages per `AssetClass`, e.g. "stocks=50;gold=20".
    var allocationTargetsRaw: String = ""
    /// Rebalance only when a class drifts more than this many percentage points from target.
    var rebalanceBandPercent: Decimal = 5

    // MARK: Relationships
    @Relationship(deleteRule: .cascade, inverse: \FinancialAccount.space)
    var accounts: [FinancialAccount]? = []

    @Relationship(deleteRule: .cascade, inverse: \BudgetCategory.space)
    var categories: [BudgetCategory]? = []

    @Relationship(deleteRule: .cascade, inverse: \Transaction.space)
    var transactions: [Transaction]? = []

    @Relationship(deleteRule: .cascade, inverse: \AssetHolding.space)
    var holdings: [AssetHolding]? = []

    @Relationship(deleteRule: .cascade, inverse: \SavingsGoal.space)
    var goals: [SavingsGoal]? = []

    @Relationship(deleteRule: .cascade, inverse: \RecurringRule.space)
    var recurringRules: [RecurringRule]? = []

    @Relationship(deleteRule: .cascade, inverse: \NetWorthSnapshot.space)
    var netWorthSnapshots: [NetWorthSnapshot]? = []

    init(
        name: String,
        baseCurrencyCode: String,
        symbolName: String = "person.crop.circle",
        sortOrder: Int = 0,
        paydayDay: Int = 25,
        shiftsPaydayOffWeekend: Bool = false,
        weekendWeekdays: [Int] = [1, 7]
    ) {
        self.name = name
        self.baseCurrencyCode = baseCurrencyCode.uppercased()
        self.symbolName = symbolName
        self.sortOrder = sortOrder
        self.paydayDay = min(max(paydayDay, 1), 31)
        self.shiftsPaydayOffWeekend = shiftsPaydayOffWeekend
        self.weekendWeekdays = weekendWeekdays
        self.createdAt = .now
    }
}

extension Space {
    var paydaySchedule: PaydaySchedule {
        PaydaySchedule(
            payday: paydayDay,
            shiftsWeekendToPreviousWeekday: shiftsPaydayOffWeekend,
            weekendWeekdays: Set(weekendWeekdays)
        )
    }

    func paydayCalculator(calendar: Calendar = .current) -> PaydayCycleCalculator {
        PaydayCycleCalculator(schedule: paydaySchedule, calendar: calendar)
    }

    var exchangeRates: [String: Decimal] {
        get { DecimalStringMap.decode(exchangeRatesRaw) }
        set { exchangeRatesRaw = DecimalStringMap.encode(newValue) }
    }

    /// Base-currency units per 1 unit of `code`. `1` for the base currency, `nil` if unknown.
    func exchangeRate(toBaseFrom code: String) -> Decimal? {
        let normalized = code.uppercased()
        if normalized == baseCurrencyCode.uppercased() { return 1 }
        return exchangeRates[normalized]
    }

    func setExchangeRate(_ rate: Decimal, for code: String) {
        var rates = exchangeRates
        rates[code.uppercased()] = rate
        exchangeRates = rates
    }

    var allocationTargets: [AssetClass: Decimal] {
        get {
            var result: [AssetClass: Decimal] = [:]
            for (key, value) in DecimalStringMap.decode(allocationTargetsRaw) {
                if let assetClass = AssetClass(rawValue: key) { result[assetClass] = value }
            }
            return result
        }
        set {
            var raw: [String: Decimal] = [:]
            for (key, value) in newValue { raw[key.rawValue] = value }
            allocationTargetsRaw = DecimalStringMap.encode(raw)
        }
    }

    var activeAccounts: [FinancialAccount] {
        (accounts ?? []).filter { !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }
    }

    var activeExpenseCategories: [BudgetCategory] {
        (categories ?? [])
            .filter { !$0.isArchived && $0.kind == .expense }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    var totalHoldingsValue: Decimal {
        MoneyMath.sum((holdings ?? []).map { $0.marketValue(currencyCode: baseCurrencyCode) })
    }

    /// Cash + savings + receivables + investments − card debt − loans, in base currency.
    func netWorth(asOf date: Date = .now) -> Decimal {
        let accountsTotal = MoneyMath.sum(activeAccounts.map { $0.balance(upTo: date) })
        return MoneyMath.round(accountsTotal + totalHoldingsValue, currencyCode: baseCurrencyCode)
    }
}
