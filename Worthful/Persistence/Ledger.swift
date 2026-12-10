import Foundation
import SwiftData

/// The one place that creates transactions, so FX conversion and relationship wiring
/// are always consistent. Objects are inserted before relationships are set
/// (the SwiftData-safe order).
@MainActor
enum Ledger {
    @discardableResult
    static func record(
        _ kind: TransactionKind,
        amount: Decimal,
        currencyCode: String? = nil,
        exchangeRateToBase: Decimal? = nil,
        date: Date,
        merchant: String = "",
        note: String = "",
        account: FinancialAccount,
        transferTo destination: FinancialAccount? = nil,
        category: BudgetCategory? = nil,
        source: TransactionSource = .manual,
        needsReview: Bool = false,
        in context: ModelContext
    ) -> Transaction {
        let space = account.space
        let baseCode = (space?.baseCurrencyCode ?? currencyCode ?? "USD").uppercased()
        let code = (currencyCode ?? baseCode).uppercased()

        var flagged = needsReview
        let rate: Decimal
        if code == baseCode {
            rate = 1
        } else if let explicit = exchangeRateToBase, explicit > 0 {
            rate = explicit
        } else if let known = space?.exchangeRate(toBaseFrom: code) {
            rate = known
        } else {
            // Unknown rate: store 1:1 so nothing is lost, and ask the user to fix it.
            rate = 1
            flagged = true
        }

        let transaction = Transaction(
            amount: amount,
            currencyCode: code,
            exchangeRateToBase: rate,
            baseCurrencyCode: baseCode,
            kind: kind,
            date: date,
            merchant: merchant,
            note: note,
            source: source,
            needsReview: flagged
        )
        context.insert(transaction)
        transaction.space = space
        transaction.account = account
        transaction.transferToAccount = kind == .transfer ? destination : nil
        transaction.category = kind == .transfer ? nil : category
        return transaction
    }
}
