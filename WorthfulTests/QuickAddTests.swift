import Foundation
import SwiftData
import Testing
@testable import Worthful

@Suite("Amount input")
struct AmountInputTests {
    func typed(_ keys: String, fractionDigits: Int = 2) -> AmountInput {
        var input = AmountInput(fractionDigits: fractionDigits)
        for key in keys {
            if key == "." {
                input.appendDecimalSeparator()
            } else if key == "<" {
                input.deleteLast()
            } else if let digit = key.wholeNumberValue {
                input.append(digit: digit)
            }
        }
        return input
    }

    @Test("Limits fraction digits to the currency")
    func fractionLimit() {
        #expect(typed("12.507").text == "12.50")
        #expect(typed("12.507").decimal == .money("12.5"))
        #expect(typed("1.2345", fractionDigits: 3).text == "1.234")
    }

    @Test("Zero-decimal currencies ignore the separator")
    func zeroDecimal() {
        #expect(typed("1.200", fractionDigits: 0).text == "1200")
    }

    @Test("Leading zeros collapse; a leading separator becomes 0.")
    func leadingZeros() {
        #expect(typed("005").text == "5")
        #expect(typed(".5").text == "0.5")
        #expect(typed("..5").text == "0.5")
    }

    @Test("Backspace and trailing separator")
    func backspace() {
        #expect(typed("12.<").text == "12")
        #expect(typed("0.<<").text == "")
        #expect(typed("12.").decimal == 12)
        #expect(typed("").isZero)
    }

    @Test("Integer digits are capped")
    func integerCap() {
        #expect(typed("123456789012").text.count == AmountInput.maxIntegerDigits)
    }

    @Test("Changing currency trims fraction digits")
    func setFractionDigits() {
        var input = typed("12.345", fractionDigits: 3)
        input.setFractionDigits(2)
        #expect(input.text == "12.34")
        input.setFractionDigits(0)
        #expect(input.text == "12")
    }

    @Test("Display text groups thousands and uses the locale separator")
    func display() {
        let input = typed("1234.5")
        #expect(input.displayText(locale: Locale(identifier: "en_US")) == "1,234.5")
        #expect(input.displayText(locale: Locale(identifier: "de_DE")) == "1.234,5")
        #expect(typed("").displayText(locale: Locale(identifier: "en_US")) == "0")
    }
}

@MainActor
@Suite("Quick-add draft")
struct QuickAddDraftTests {
    let container: ModelContainer
    let context: ModelContext
    let defaults: UserDefaults
    let space: Space
    let cash: FinancialAccount
    let card: FinancialAccount
    let dining: BudgetCategory
    let groceries: BudgetCategory

    init() throws {
        container = try ModelContainer(
            for: WorthfulModelContainer.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = container.mainContext
        defaults = UserDefaults(suiteName: "worthful-tests-\(UUID().uuidString)") ?? .standard

        space = Space(name: "Test", baseCurrencyCode: "SAR")
        context.insert(space)
        space.setExchangeRate(.money("3.75"), for: "USD")

        cash = FinancialAccount(name: "Cash", accountType: .cashWallet, openingBalance: 500, sortOrder: 0)
        context.insert(cash)
        cash.space = space

        card = FinancialAccount(name: "Rewards Visa", accountType: .creditCard, sortOrder: 1)
        context.insert(card)
        card.space = space
        card.isDefaultForApplePay = true

        dining = BudgetCategory(name: "Dining", merchantKeywords: "starbucks, cafe", sortOrder: 0)
        context.insert(dining)
        dining.space = space

        groceries = BudgetCategory(name: "Groceries", merchantKeywords: "danube", sortOrder: 1)
        context.insert(groceries)
        groceries.space = space

        try context.save()
    }

    func enter(_ keys: String, into draft: QuickAddDraft) {
        for key in keys {
            if key == "." { draft.amount.appendDecimalSeparator() }
            else if let digit = key.wholeNumberValue { draft.amount.append(digit: digit) }
        }
    }

    @Test("Defaults to the Apple Pay card, then remembers the last account used")
    func accountPreference() throws {
        let first = QuickAddDraft(space: space, defaults: defaults)
        #expect(first.account?.persistentModelID == card.persistentModelID)

        first.account = cash
        enter("10", into: first)
        try first.save(in: context)

        let second = QuickAddDraft(space: space, defaults: defaults)
        #expect(second.account?.persistentModelID == cash.persistentModelID)
    }

    @Test("Merchant suggests a category until the user picks one")
    func categorySuggestion() {
        let draft = QuickAddDraft(space: space, defaults: defaults)
        draft.merchant = "Starbucks Olaya"
        draft.merchantDidChange()
        #expect(draft.category?.persistentModelID == dining.persistentModelID)
        #expect(draft.isShowingSuggestion)

        draft.select(groceries)
        draft.merchant = "Cafe"
        draft.merchantDidChange()
        #expect(draft.category?.persistentModelID == groceries.persistentModelID)
        #expect(!draft.isShowingSuggestion)
    }

    @Test("Validation blocks zero amounts and bad rates")
    func validation() {
        let draft = QuickAddDraft(space: space, defaults: defaults)
        #expect(draft.validationError == .invalidAmount)

        enter("20", into: draft)
        #expect(draft.canSave)

        draft.setCurrency("GBP") // no stored rate
        #expect(draft.validationError == .invalidExchangeRate)
        draft.rateText = "4,9"
        #expect(draft.exchangeRate == Decimal.money("4.9"))
        #expect(draft.canSave)
    }

    @Test("Foreign expense uses the typed rate and can remember it")
    func foreignCurrency() throws {
        let draft = QuickAddDraft(space: space, defaults: defaults)
        draft.setCurrency("USD")
        #expect(draft.rateText == "3.75")
        draft.rateText = "3.76"
        draft.rememberRate = true
        enter("49.99", into: draft)
        #expect(draft.baseAmountPreview == Decimal.money("187.96"))

        let transaction = try draft.save(in: context)
        #expect(transaction.currencyCode == "USD")
        #expect(transaction.baseAmount == .money("187.96"))
        #expect(transaction.source == .manual)
        #expect(space.exchangeRate(toBaseFrom: "USD") == Decimal.money("3.76"))
    }

    @Test("Transfers need a different destination and skip categories")
    func transfer() throws {
        let draft = QuickAddDraft(space: space, defaults: defaults)
        draft.account = cash
        draft.setKind(.transfer)
        #expect(draft.destination?.persistentModelID == card.persistentModelID)

        enter("300", into: draft)
        draft.destination = cash
        #expect(draft.validationError == .invalidTransferDestination)

        draft.destination = card
        let transaction = try draft.save(in: context)
        #expect(transaction.kind == .transfer)
        #expect(transaction.category == nil)
        #expect(cash.balance() == 200)
        #expect(card.balance() == 300)
    }

    @Test("Save & New keeps account and currency but clears the entry")
    func resetForNext() throws {
        let draft = QuickAddDraft(space: space, defaults: defaults)
        draft.merchant = "Danube"
        draft.merchantDidChange()
        enter("88", into: draft)
        try draft.save(in: context)
        draft.resetForNextEntry()

        #expect(draft.amount.isZero)
        #expect(draft.merchant.isEmpty)
        #expect(draft.category == nil)
        #expect(draft.account?.persistentModelID == card.persistentModelID)
        #expect(draft.currencyCode == "SAR")
        #expect(groceries.transactions?.count == 1)
    }
}
