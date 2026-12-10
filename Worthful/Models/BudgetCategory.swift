import Foundation
import SwiftData

@Model
final class BudgetCategory {
    var uuid: UUID = UUID()
    var name: String = ""
    var symbolName: String = "tag"
    var colorHex: String = "#30D158"
    var kindRaw: String = CategoryKind.expense.rawValue
    /// Budget for one payday-to-payday cycle, in the Space's base currency.
    var budgetPerCycle: Decimal = 0
    var rolloverPolicyRaw: String = RolloverPolicy.none.rawValue
    /// Comma-separated merchant keywords for auto-categorizing (e.g. "starbucks, cafe").
    var merchantKeywords: String = ""
    var sortOrder: Int = 0
    var isArchived: Bool = false

    var space: Space?

    @Relationship(deleteRule: .nullify, inverse: \Transaction.category)
    var transactions: [Transaction]? = []

    @Relationship(deleteRule: .nullify, inverse: \RecurringRule.category)
    var recurringRules: [RecurringRule]? = []

    init(
        name: String,
        kind: CategoryKind = .expense,
        budgetPerCycle: Decimal = 0,
        symbolName: String = "tag",
        colorHex: String = "#30D158",
        rolloverPolicy: RolloverPolicy = .none,
        merchantKeywords: String = "",
        sortOrder: Int = 0
    ) {
        self.name = name
        self.kindRaw = kind.rawValue
        self.budgetPerCycle = budgetPerCycle
        self.symbolName = symbolName
        self.colorHex = colorHex
        self.rolloverPolicyRaw = rolloverPolicy.rawValue
        self.merchantKeywords = merchantKeywords
        self.sortOrder = sortOrder
    }
}

extension BudgetCategory {
    var kind: CategoryKind {
        get { CategoryKind(rawValue: kindRaw) ?? .expense }
        set { kindRaw = newValue.rawValue }
    }

    var rolloverPolicy: RolloverPolicy {
        get { RolloverPolicy(rawValue: rolloverPolicyRaw) ?? .none }
        set { rolloverPolicyRaw = newValue.rawValue }
    }

    var keywordList: [String] {
        merchantKeywords
            .split(separator: ",")
            .map { CardMatcher.normalize(String($0)) }
            .filter { !$0.isEmpty }
    }

    /// True when any keyword appears in the normalized merchant name.
    func matches(merchant: String) -> Bool {
        let normalized = CardMatcher.normalize(merchant)
        guard !normalized.isEmpty else { return false }
        return keywordList.contains { normalized.contains($0) }
    }
}
