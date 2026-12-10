import Foundation
import SwiftData

/// A ledger entry. `Transaction` shadows SwiftUI's `Transaction` inside this module;
/// if you ever need SwiftUI's, write `SwiftUI.Transaction`.
///
/// `amount` is always positive and in the original currency; `kind` gives the direction.
/// `baseAmount` is frozen at entry time using `exchangeRateToBase`.
@Model
final class Transaction {
    var uuid: UUID = UUID()
    /// Positive amount in `currencyCode`.
    var amount: Decimal = 0
    /// ISO 4217 code of the original amount.
    var currencyCode: String = "USD"
    /// Base-currency units per 1 unit of `currencyCode`, captured at entry time.
    var exchangeRateToBase: Decimal = 1
    /// `amount × exchangeRateToBase`, rounded to the Space's base currency minor units.
    var baseAmount: Decimal = 0

    var kindRaw: String = TransactionKind.expense.rawValue
    var sourceRaw: String = TransactionSource.manual.rawValue
    var date: Date = Date.now
    var merchant: String = ""
    var note: String = ""
    /// Set when something was guessed (unmatched card, unknown FX rate, no category).
    var needsReview: Bool = false
    /// Stable hash for de-duplicating CSV imports.
    var importFingerprint: String = ""
    var createdAt: Date = Date.now

    // MARK: Relationships (inverses are declared on the other side)
    var space: Space?
    /// Source account (for transfers: the account money leaves).
    var account: FinancialAccount?
    /// Destination account for transfers (e.g. paying a credit card from debit).
    var transferToAccount: FinancialAccount?
    var category: BudgetCategory?
    /// Set when the transaction was posted from a recurring bill/income.
    var recurringRule: RecurringRule?

    @Relationship(deleteRule: .nullify, inverse: \GoalContribution.transaction)
    var goalContributions: [GoalContribution]? = []

    init(
        amount: Decimal,
        currencyCode: String,
        exchangeRateToBase: Decimal,
        baseCurrencyCode: String,
        kind: TransactionKind,
        date: Date,
        merchant: String = "",
        note: String = "",
        source: TransactionSource = .manual,
        needsReview: Bool = false
    ) {
        let positive = abs(amount)
        self.amount = MoneyMath.round(positive, currencyCode: currencyCode)
        self.currencyCode = currencyCode.uppercased()
        self.exchangeRateToBase = exchangeRateToBase
        self.baseAmount = MoneyMath.convertToBase(positive, rate: exchangeRateToBase, baseCurrencyCode: baseCurrencyCode)
        self.kindRaw = kind.rawValue
        self.sourceRaw = source.rawValue
        self.date = date
        self.merchant = merchant
        self.note = note
        self.needsReview = needsReview
        self.createdAt = .now
    }
}

extension Transaction {
    var kind: TransactionKind {
        get { TransactionKind(rawValue: kindRaw) ?? .expense }
        set { kindRaw = newValue.rawValue }
    }

    var source: TransactionSource {
        get { TransactionSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    var isForeignCurrency: Bool {
        guard let base = space?.baseCurrencyCode else { return false }
        return currencyCode.uppercased() != base.uppercased()
    }

    /// Recomputes `baseAmount` after the user edits the amount or rate.
    func recalculateBaseAmount() {
        let base = space?.baseCurrencyCode ?? currencyCode
        baseAmount = MoneyMath.convertToBase(amount, rate: exchangeRateToBase, baseCurrencyCode: base)
    }
}
