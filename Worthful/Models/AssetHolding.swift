import Foundation
import SwiftData

/// An investment position. Prices are entered in the Space's base currency.
@Model
final class AssetHolding {
    var uuid: UUID = UUID()
    var name: String = ""
    var ticker: String = ""
    var assetClassRaw: String = AssetClass.stocks.rawValue
    /// Units held (shares, coins, grams of gold, fund units, or 1 for a property).
    var quantity: Decimal = 0
    var averageUnitCost: Decimal = 0
    var currentUnitPrice: Decimal = 0
    var priceUpdatedAt: Date = Date.now
    var notes: String = ""
    var createdAt: Date = Date.now

    var space: Space?

    init(
        name: String,
        ticker: String = "",
        assetClass: AssetClass,
        quantity: Decimal,
        averageUnitCost: Decimal,
        currentUnitPrice: Decimal
    ) {
        self.name = name
        self.ticker = ticker
        self.assetClassRaw = assetClass.rawValue
        self.quantity = quantity
        self.averageUnitCost = averageUnitCost
        self.currentUnitPrice = currentUnitPrice
        self.priceUpdatedAt = .now
        self.createdAt = .now
    }
}

extension AssetHolding {
    var assetClass: AssetClass {
        get { AssetClass(rawValue: assetClassRaw) ?? .other }
        set { assetClassRaw = newValue.rawValue }
    }

    func marketValue(currencyCode: String) -> Decimal {
        MoneyMath.round(quantity * currentUnitPrice, currencyCode: currencyCode)
    }

    func costBasis(currencyCode: String) -> Decimal {
        MoneyMath.round(quantity * averageUnitCost, currencyCode: currencyCode)
    }

    func unrealizedGain(currencyCode: String) -> Decimal {
        marketValue(currencyCode: currencyCode) - costBasis(currencyCode: currencyCode)
    }
}
