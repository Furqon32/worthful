import Foundation
import Observation
import SwiftData

enum QuickAddError: LocalizedError, Equatable {
    case invalidAmount
    case missingAccount
    case invalidExchangeRate
    case invalidTransferDestination

    var errorDescription: String? {
        switch self {
        case .invalidAmount: "Enter an amount above zero."
        case .missingAccount: "Choose an account."
        case .invalidExchangeRate: "Enter an exchange rate above zero."
        case .invalidTransferDestination: "Choose a different account to transfer to."
        }
    }
}

/// Everything the Quick-Add sheet edits, plus validation and saving. UI-free so it can be unit tested.
@MainActor
@Observable
final class QuickAddDraft {
    let space: Space
    private let defaults: UserDefaults

    private(set) var kind: TransactionKind = .expense
    var amount: AmountInput
    private(set) var currencyCode: String
    /// Base-currency units per 1 unit of `currencyCode`, as typed.
    var rateText: String = ""
    /// Store the typed rate on the Space for next time.
    var rememberRate: Bool = false
    var merchant: String = ""
    var note: String = ""
    var date: Date = .now
    var account: FinancialAccount?
    var destination: FinancialAccount?
    private(set) var category: BudgetCategory?
    private(set) var categoryPickedManually: Bool = false

    /// Currencies always offered in the picker besides the base and any stored rates.
    static let commonCurrencies = ["USD", "EUR", "GBP", "SAR", "AED"]

    init(space: Space, defaults: UserDefaults = .standard) {
        self.space = space
        self.defaults = defaults
        let base = space.baseCurrencyCode.uppercased()
        self.currencyCode = base
        self.amount = AmountInput(fractionDigits: MoneyMath.minorUnitDigits(for: base))
        self.account = Self.preferredAccount(in: space, defaults: defaults)
    }

    // MARK: Derived state

    var accounts: [FinancialAccount] { space.activeAccounts }

    var destinationAccounts: [FinancialAccount] {
        accounts.filter { $0.persistentModelID != account?.persistentModelID }
    }

    var categories: [BudgetCategory] {
        let wanted: CategoryKind = kind == .income ? .income : .expense
        return (space.categories ?? [])
            .filter { !$0.isArchived && $0.kind == wanted }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    var suggestedCategory: BudgetCategory? {
        guard kind != .transfer else { return nil }
        return categories.first { $0.matches(merchant: merchant) }
    }

    var isShowingSuggestion: Bool {
        guard !categoryPickedManually, let category, let suggested = suggestedCategory else { return false }
        return category.persistentModelID == suggested.persistentModelID
    }

    var availableCurrencies: [String] {
        let base = space.baseCurrencyCode.uppercased()
        var result = [base]
        for code in space.exchangeRates.keys.sorted() + Self.commonCurrencies + [currencyCode] where !result.contains(code) {
            result.append(code)
        }
        return result
    }

    var isForeignCurrency: Bool { currencyCode != space.baseCurrencyCode.uppercased() }

    /// `1` for the base currency; `nil` when a foreign rate is missing or not positive.
    var exchangeRate: Decimal? {
        guard isForeignCurrency else { return 1 }
        let normalized = rateText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let rate = MoneyMath.decimal(normalized), rate > 0 else { return nil }
        return rate
    }

    var baseAmountPreview: Decimal? {
        guard let rate = exchangeRate else { return nil }
        return MoneyMath.convertToBase(amount.decimal, rate: rate, baseCurrencyCode: space.baseCurrencyCode)
    }

    var validationError: QuickAddError? {
        if amount.decimal <= 0 { return .invalidAmount }
        guard let account else { return .missingAccount }
        if exchangeRate == nil { return .invalidExchangeRate }
        if kind == .transfer {
            guard let destination, destination.persistentModelID != account.persistentModelID else {
                return .invalidTransferDestination
            }
        }
        return nil
    }

    var canSave: Bool { validationError == nil }

    var saveTitle: String {
        switch kind {
        case .expense: "Save Expense"
        case .income: "Save Income"
        case .transfer: "Save Transfer"
        }
    }

    // MARK: Mutations

    func setKind(_ newKind: TransactionKind) {
        guard newKind != kind else { return }
        kind = newKind
        category = nil
        categoryPickedManually = false
        if newKind == .transfer {
            destination = destinationAccounts.first { $0.accountType == .creditCard } ?? destinationAccounts.first
        } else {
            category = suggestedCategory
        }
    }

    func setCurrency(_ code: String) {
        let normalized = code.uppercased()
        currencyCode = normalized
        amount.setFractionDigits(MoneyMath.minorUnitDigits(for: normalized))
        rateText = isForeignCurrency ? (space.exchangeRate(toBaseFrom: normalized)?.description ?? "") : ""
        rememberRate = false
    }

    /// Tapping the selected category again clears it.
    func select(_ tapped: BudgetCategory) {
        if category?.persistentModelID == tapped.persistentModelID {
            category = nil
        } else {
            category = tapped
        }
        categoryPickedManually = true
    }

    /// Call when the merchant text changes; follows keyword suggestions until the user picks manually.
    func merchantDidChange() {
        guard !categoryPickedManually, kind != .transfer else { return }
        category = suggestedCategory
    }

    @discardableResult
    func save(in context: ModelContext) throws -> Transaction {
        if let error = validationError { throw error }
        guard let account, let rate = exchangeRate else { throw QuickAddError.missingAccount }

        if isForeignCurrency && rememberRate {
            space.setExchangeRate(rate, for: currencyCode)
        }

        let transaction = Ledger.record(
            kind,
            amount: amount.decimal,
            currencyCode: currencyCode,
            exchangeRateToBase: rate,
            date: date,
            merchant: merchant.trimmingCharacters(in: .whitespacesAndNewlines),
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            account: account,
            transferTo: kind == .transfer ? destination : nil,
            category: kind == .transfer ? nil : category,
            source: .manual,
            in: context
        )
        try context.save()
        defaults.set(account.uuid.uuidString, forKey: Self.lastAccountKey(for: space))
        return transaction
    }

    /// "Save & New": keep kind, account, currency, rate and date; clear the rest.
    func resetForNextEntry() {
        amount.clear()
        merchant = ""
        note = ""
        category = nil
        categoryPickedManually = false
    }

    // MARK: Account preference

    static func lastAccountKey(for space: Space) -> String {
        "worthful.quickAdd.lastAccount.\(space.uuid.uuidString)"
    }

    /// Last account used in this Space → default Apple Pay card → first card → first account.
    static func preferredAccount(in space: Space, defaults: UserDefaults) -> FinancialAccount? {
        let accounts = space.activeAccounts
        if let raw = defaults.string(forKey: lastAccountKey(for: space)),
           let remembered = accounts.first(where: { $0.uuid.uuidString == raw }) {
            return remembered
        }
        return accounts.first(where: \.isDefaultForApplePay)
            ?? accounts.first(where: { $0.accountType.isPaymentCard })
            ?? accounts.first
    }
}
