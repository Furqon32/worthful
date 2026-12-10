import Foundation

/// Stored on models as raw `String`s so CloudKit sees plain strings and predicates stay simple.
enum AccountType: String, Codable, CaseIterable, Identifiable, Sendable {
    case cashWallet
    case debitCard
    case creditCard
    case savings
    case loanReceivable

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cashWallet: "Cash Wallet"
        case .debitCard: "Debit Card"
        case .creditCard: "Credit Card"
        case .savings: "Savings"
        case .loanReceivable: "Loan / Receivable"
        }
    }

    var systemImage: String {
        switch self {
        case .cashWallet: "banknote"
        case .debitCard: "creditcard"
        case .creditCard: "creditcard.fill"
        case .savings: "building.columns"
        case .loanReceivable: "arrow.left.arrow.right.circle"
        }
    }

    /// Cards that can appear in Apple Pay.
    var isPaymentCard: Bool { self == .debitCard || self == .creditCard }
}

enum TransactionKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case expense
    case income
    case transfer

    var id: String { rawValue }
}

enum TransactionSource: String, Codable, CaseIterable, Sendable {
    case manual
    case applePay
    case csvImport
    case recurring
    case sampleData
}

enum CategoryKind: String, Codable, CaseIterable, Sendable {
    case expense
    case income
}

/// What happens to a category's unused (or overspent) budget at the next payday.
enum RolloverPolicy: String, Codable, CaseIterable, Sendable {
    /// Every cycle starts fresh.
    case none
    /// Unspent money carries forward; overspending is forgiven.
    case surplusOnly
    /// Unspent money carries forward and overspending reduces next cycle's budget.
    case surplusAndDeficit
}

enum AssetClass: String, Codable, CaseIterable, Identifiable, Sendable {
    case stocks
    case crypto
    case gold
    case funds
    case realEstate
    case other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .stocks: "Stocks"
        case .crypto: "Crypto"
        case .gold: "Gold"
        case .funds: "Funds"
        case .realEstate: "Real Estate"
        case .other: "Other"
        }
    }

    var systemImage: String {
        switch self {
        case .stocks: "chart.line.uptrend.xyaxis"
        case .crypto: "bitcoinsign.circle"
        case .gold: "circle.hexagongrid.fill"
        case .funds: "chart.pie"
        case .realEstate: "house"
        case .other: "square.stack.3d.up"
        }
    }

    /// Fixed colour per class so charts stay consistent across screens.
    var colorHex: String {
        switch self {
        case .stocks: "#0A84FF"
        case .crypto: "#FF9F0A"
        case .gold: "#FFD60A"
        case .funds: "#30D158"
        case .realEstate: "#BF5AF2"
        case .other: "#8E8E93"
        }
    }
}

/// Precise `[String: Decimal]` <-> `String` storage ("USD=3.75;EUR=4.05").
/// Avoids JSON number round-trips through `Double`.
enum DecimalStringMap {
    static func decode(_ raw: String) -> [String: Decimal] {
        var result: [String: Decimal] = [:]
        for pair in raw.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, let value = MoneyMath.decimal(String(parts[1])) else { continue }
            result[String(parts[0])] = value
        }
        return result
    }

    static func encode(_ map: [String: Decimal]) -> String {
        map.keys.sorted()
            .compactMap { key in map[key].map { "\(key)=\($0.description)" } }
            .joined(separator: ";")
    }
}
