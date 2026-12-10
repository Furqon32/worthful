import Foundation
import SwiftData

/// One point of net worth history per Space per day (base currency).
/// Holdings have no price history, so past net worth can only be known from these snapshots.
@Model
final class NetWorthSnapshot {
    var uuid: UUID = UUID()
    /// Start of the day this snapshot describes.
    var date: Date = Date.now
    /// Sum of positive account balances (cash, debit, savings, money owed to you).
    var assets: Decimal = 0
    /// Sum of negative account balances (card debt, loans), stored as a negative number.
    var liabilities: Decimal = 0
    /// Market value of all holdings.
    var investments: Decimal = 0
    var netWorth: Decimal = 0
    var currencyCode: String = "USD"
    var updatedAt: Date = Date.now

    var space: Space?

    init(date: Date, assets: Decimal, liabilities: Decimal, investments: Decimal, currencyCode: String) {
        self.date = date
        self.assets = assets
        self.liabilities = liabilities
        self.investments = investments
        self.netWorth = assets + liabilities + investments
        self.currencyCode = currencyCode
        self.updatedAt = .now
    }
}
