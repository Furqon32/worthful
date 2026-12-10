import Foundation
import SwiftData
import Testing
@testable import Worthful

@Suite("Amount text parser")
struct AmountTextParserTests {
    @Test("Common Wallet / Shortcuts formats", arguments: [
        ("SAR 1,234.50", "1234.50", "SAR"),
        ("12,50 €", "12.50", "EUR"),
        ("$5", "5", "USD"),
        ("1.234,56 EUR", "1234.56", "EUR"),
        ("1,234", "1234", nil),
        ("KWD 1.234", "1.234", "KWD"),
        ("١٢٫٥٠ ر.س", "12.50", "SAR"),
        ("-23.10 USD", "-23.10", "USD"),
        ("(8.00)", "-8.00", nil),
        ("¥1200", "1200", "JPY")
    ] as [(String, String, String?)])
    func parses(input: String, expected: String, code: String?) throws {
        let parsed = try #require(AmountTextParser.parse(input))
        #expect(parsed.value == .money(expected))
        #expect(parsed.currencyCode == code)
    }

    @Test("Rejects text without digits")
    func rejectsGarbage() {
        #expect(AmountTextParser.parse("") == nil)
        #expect(AmountTextParser.parse("SAR") == nil)
    }
}

@Suite("Card matcher")
struct CardMatcherTests {
    let candidates = [
        CardCandidate(index: 0, name: "Cash Wallet", last4: "", aliases: [], isPaymentCard: false),
        CardCandidate(index: 1, name: "Everyday Debit", last4: "4821", aliases: ["Mada"], isPaymentCard: true),
        CardCandidate(index: 2, name: "Rewards Visa", last4: "9034", aliases: ["Visa Signature"], isPaymentCard: true)
    ]

    @Test("Last four digits win", arguments: ["4821", "Mada •••• 4821", "Card ending ٤٨٢١"])
    func matchesLast4(input: String) {
        #expect(CardMatcher.bestMatch(for: input, among: candidates)?.index == 1)
    }

    @Test("Name and alias matching is case and accent insensitive")
    func matchesNames() {
        #expect(CardMatcher.bestMatch(for: "REWARDS VISA", among: candidates)?.index == 2)
        #expect(CardMatcher.bestMatch(for: "Visa Signature", among: candidates)?.index == 2)
        #expect(CardMatcher.bestMatch(for: "Everyday", among: candidates)?.index == 1)
    }

    @Test("Unknown cards and unmatched digits return nil")
    func noMatch() {
        #expect(CardMatcher.bestMatch(for: "Apple Card", among: candidates) == nil)
        #expect(CardMatcher.bestMatch(for: "1111", among: candidates) == nil)
        #expect(CardMatcher.bestMatch(for: "", among: candidates) == nil)
    }
}

@MainActor
@Suite("Apple Pay logging service")
struct ApplePayLoggingServiceTests {
    let container: ModelContainer
    let context: ModelContext
    let debit: FinancialAccount
    let card: FinancialAccount
    let dining: BudgetCategory

    init() throws {
        container = try ModelContainer(
            for: WorthfulModelContainer.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = container.mainContext

        let space = Space(name: "Test", baseCurrencyCode: "SAR")
        context.insert(space)
        space.setExchangeRate(.money("3.75"), for: "USD")

        debit = FinancialAccount(name: "Everyday Debit", accountType: .debitCard, openingBalance: 1_000, sortOrder: 0)
        context.insert(debit)
        debit.space = space
        debit.cardLast4 = "4821"

        card = FinancialAccount(name: "Rewards Visa", accountType: .creditCard, sortOrder: 1)
        context.insert(card)
        card.space = space
        card.cardLast4 = "9034"
        card.isDefaultForApplePay = true

        dining = BudgetCategory(name: "Dining", budgetPerCycle: 800, merchantKeywords: "starbucks, cafe")
        context.insert(dining)
        dining.space = space

        try context.save()
    }

    @Test("Logs to the card matched by last 4 and auto-categorizes")
    func logsAndCategorizes() throws {
        let service = ApplePayLoggingService(context: context)
        let outcome = try service.log(ApplePayTransactionInput(
            amountText: "SAR 18.00", currencyCode: nil, merchant: "Starbucks",
            cardNameOrLast4: "Rewards Visa •••• 9034", date: .now
        ))
        #expect(outcome.status == .logged)
        #expect(!outcome.needsReview)

        let logged = try #require(card.transactions?.first)
        #expect(logged.baseAmount == 18)
        #expect(logged.category?.name == "Dining")
        #expect(logged.source == .applePay)
    }

    @Test("Second identical trigger within the window is skipped")
    func skipsDuplicates() throws {
        let service = ApplePayLoggingService(context: context)
        let date = Date.now
        let input = ApplePayTransactionInput(amountText: "SAR 18.00", currencyCode: nil, merchant: "Starbucks",
                                             cardNameOrLast4: "9034", date: date)
        _ = try service.log(input)
        let second = try service.log(input)
        #expect(second.status == .duplicateSkipped)
        #expect(card.transactions?.count == 1)
    }

    @Test("Foreign currency converts with the Space rate")
    func convertsForeignCurrency() throws {
        let service = ApplePayLoggingService(context: context)
        let outcome = try service.log(ApplePayTransactionInput(
            amountText: "$10.00", currencyCode: nil, merchant: "Some Online Shop",
            cardNameOrLast4: "4821", date: .now
        ))
        let logged = try #require(debit.transactions?.first)
        #expect(logged.currencyCode == "USD")
        #expect(logged.exchangeRateToBase == .money("3.75"))
        #expect(logged.baseAmount == .money("37.50"))
        #expect(outcome.needsReview) // no category matched
        #expect(debit.balance() == .money("962.50"))
    }

    @Test("Unmatched card falls back to the default Apple Pay account and flags review")
    func fallsBackToDefault() throws {
        let service = ApplePayLoggingService(context: context)
        let outcome = try service.log(ApplePayTransactionInput(
            amountText: "25", currencyCode: "SAR", merchant: "Cafe Bateel",
            cardNameOrLast4: "Unknown Card", date: .now
        ))
        #expect(outcome.needsReview)
        #expect(card.transactions?.count == 1)
    }

    @Test("Unreadable amount throws")
    func throwsOnBadAmount() {
        let service = ApplePayLoggingService(context: context)
        #expect(throws: ApplePayIntentError.self) {
            try service.log(ApplePayTransactionInput(amountText: "free", currencyCode: nil, merchant: "",
                                                     cardNameOrLast4: "", date: .now))
        }
    }
}
