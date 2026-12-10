import Foundation
import SwiftData

struct ApplePayTransactionInput: Sendable {
    let amountText: String
    let currencyCode: String?
    let merchant: String
    let cardNameOrLast4: String
    let date: Date
}

struct ApplePayLogOutcome: Sendable {
    enum Status: Sendable, Equatable {
        case logged
        case duplicateSkipped
    }

    let status: Status
    let summary: String
    let needsReview: Bool
}

enum ApplePayIntentError: Error, CustomLocalizedStringResourceConvertible {
    case unreadableAmount(String)
    case noAccounts

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .unreadableAmount(let text):
            "Worthful couldn't read the amount “\(text)”."
        case .noAccounts:
            "Add an account in Worthful before logging Apple Pay transactions."
        }
    }
}

/// All the logic behind `LogApplePayTransactionIntent`, separated so it can be unit tested
/// against an in-memory container.
@MainActor
struct ApplePayLoggingService {
    let context: ModelContext
    /// Shortcuts automations occasionally fire twice; identical entries inside this window are skipped.
    var duplicateWindow: TimeInterval = 120

    func log(_ input: ApplePayTransactionInput) throws -> ApplePayLogOutcome {
        guard let parsed = AmountTextParser.parse(input.amountText), parsed.value != 0 else {
            throw ApplePayIntentError.unreadableAmount(input.amountText)
        }

        let descriptor = FetchDescriptor<FinancialAccount>(
            predicate: #Predicate<FinancialAccount> { $0.isArchived == false },
            sortBy: [SortDescriptor(\.sortOrder)]
        )
        let accounts = try context.fetch(descriptor)
        guard !accounts.isEmpty else { throw ApplePayIntentError.noAccounts }

        // 1. Card matching.
        var needsReview = false
        let candidates = accounts.enumerated().map { pair in
            CardCandidate(
                index: pair.offset,
                name: pair.element.name,
                last4: pair.element.cardLast4,
                aliases: pair.element.aliasList,
                isPaymentCard: pair.element.accountType.isPaymentCard
            )
        }
        let account: FinancialAccount
        if let match = CardMatcher.bestMatch(for: input.cardNameOrLast4, among: candidates) {
            account = accounts[match.index]
        } else {
            needsReview = true
            account = accounts.first(where: \.isDefaultForApplePay)
                ?? accounts.first(where: { $0.accountType.isPaymentCard })
                ?? accounts[0]
        }

        // 2. Currency + direction.
        let baseCode = account.baseCurrencyCode
        let currency = Self.validatedCurrencyCode(input.currencyCode) ?? parsed.currencyCode ?? baseCode
        let kind: TransactionKind = parsed.value < 0 ? .income : .expense
        let amount = MoneyMath.round(abs(parsed.value), currencyCode: currency)
        let merchant = input.merchant.trimmingCharacters(in: .whitespacesAndNewlines)

        // 3. De-duplicate.
        let merchantKey = CardMatcher.normalize(merchant)
        let isDuplicate = (account.transactions ?? []).contains { existing in
            existing.source == .applePay
                && existing.kind == kind
                && existing.amount == amount
                && existing.currencyCode == currency
                && abs(existing.date.timeIntervalSince(input.date)) <= duplicateWindow
                && CardMatcher.normalize(existing.merchant) == merchantKey
        }
        if isDuplicate {
            return ApplePayLogOutcome(
                status: .duplicateSkipped,
                summary: "Skipped duplicate \(amount.formattedCurrency(currency)) at \(merchant.isEmpty ? "unknown merchant" : merchant).",
                needsReview: false
            )
        }

        // 4. Category from merchant keywords.
        var category: BudgetCategory?
        if kind == .expense {
            category = account.space?.activeExpenseCategories.first { $0.matches(merchant: merchant) }
            if category == nil { needsReview = true }
        }

        // 5. Record + save.
        let transaction = Ledger.record(
            kind,
            amount: amount,
            currencyCode: currency,
            date: input.date,
            merchant: merchant,
            note: input.cardNameOrLast4.isEmpty ? "" : "Apple Pay · \(input.cardNameOrLast4)",
            account: account,
            category: category,
            source: .applePay,
            needsReview: needsReview,
            in: context
        )
        try context.save()

        var summary = "\(kind == .income ? "Refund" : "Logged") \(amount.formattedCurrency(currency))"
        if !merchant.isEmpty { summary += " at \(merchant)" }
        summary += " on \(account.name)"
        if let category { summary += " (\(category.name))" }
        if transaction.needsReview { summary += " · needs review" }

        return ApplePayLogOutcome(status: .logged, summary: summary, needsReview: transaction.needsReview)
    }

    static func validatedCurrencyCode(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              trimmed.count == 3,
              Locale.Currency.isoCurrencies.contains(where: { $0.identifier == trimmed }) else { return nil }
        return trimmed
    }
}
