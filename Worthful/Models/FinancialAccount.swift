import Foundation
import SwiftData

/// A wallet, card, savings account or IOU inside a `Space`.
///
/// Sign convention (base currency of the Space):
/// - Assets are positive (cash, debit, savings, money lent to someone).
/// - Liabilities are negative (credit card debt, money you borrowed).
@Model
final class FinancialAccount {
    var uuid: UUID = UUID()
    var name: String = ""
    var accountTypeRaw: String = AccountType.cashWallet.rawValue
    var institution: String = ""
    var colorHex: String = "#0A84FF"
    var sortOrder: Int = 0
    var isArchived: Bool = false
    var createdAt: Date = Date.now

    /// Balance before any tracked transaction, effective on `openingBalanceDate`.
    var openingBalance: Decimal = 0
    var openingBalanceDate: Date = Date.now

    // MARK: Cards
    /// Last four digits printed on the card / shown in Wallet. Used for Apple Pay matching.
    var cardLast4: String = ""
    /// Extra comma-separated names Wallet might report, e.g. "Rewards Visa, Visa Signature".
    var matchAliases: String = ""
    /// Fallback account when an Apple Pay card can't be matched.
    var isDefaultForApplePay: Bool = false

    // MARK: Credit card cycle
    var creditLimit: Decimal? = nil
    /// 1–31; clamped to the month's last day.
    var statementClosingDay: Int? = nil
    /// 1–31; the first such day strictly after the statement closes.
    var paymentDueDay: Int? = nil

    // MARK: Loans / receivables (IOUs)
    var counterpartyName: String = ""
    var settleByDate: Date? = nil

    // MARK: Relationships
    var space: Space?

    @Relationship(deleteRule: .cascade, inverse: \Transaction.account)
    var transactions: [Transaction]? = []

    @Relationship(deleteRule: .nullify, inverse: \Transaction.transferToAccount)
    var incomingTransfers: [Transaction]? = []

    @Relationship(deleteRule: .nullify, inverse: \RecurringRule.account)
    var recurringRules: [RecurringRule]? = []

    @Relationship(deleteRule: .nullify, inverse: \RecurringRule.transferToAccount)
    var incomingRecurringRules: [RecurringRule]? = []

    @Relationship(deleteRule: .nullify, inverse: \SavingsGoal.linkedAccount)
    var linkedGoals: [SavingsGoal]? = []

    /// Free-form note (used for IOUs: what the money was for).
    var notes: String = ""

    init(
        name: String,
        accountType: AccountType,
        openingBalance: Decimal = 0,
        openingBalanceDate: Date = .now,
        sortOrder: Int = 0
    ) {
        self.name = name
        self.accountTypeRaw = accountType.rawValue
        self.openingBalance = openingBalance
        self.openingBalanceDate = openingBalanceDate
        self.sortOrder = sortOrder
        self.createdAt = .now
    }
}

extension FinancialAccount {
    var accountType: AccountType {
        get { AccountType(rawValue: accountTypeRaw) ?? .cashWallet }
        set { accountTypeRaw = newValue.rawValue }
    }

    var aliasList: [String] {
        matchAliases
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var baseCurrencyCode: String { space?.baseCurrencyCode ?? "USD" }

    /// Balance in the Space's base currency including transactions on or before `date`.
    func balance(upTo date: Date? = nil) -> Decimal {
        var total = openingBalance
        for tx in transactions ?? [] {
            if let date, tx.date > date { continue }
            switch tx.kind {
            case .income: total += tx.baseAmount
            case .expense, .transfer: total -= tx.baseAmount
            }
        }
        for tx in incomingTransfers ?? [] where tx.kind == .transfer {
            if let date, tx.date > date { continue }
            total += tx.baseAmount
        }
        return MoneyMath.round(total, currencyCode: baseCurrencyCode)
    }

    // MARK: Credit cards

    var creditCardSchedule: CreditCardSchedule? {
        guard accountType == .creditCard,
              let closing = statementClosingDay,
              let due = paymentDueDay else { return nil }
        return CreditCardSchedule(statementClosingDay: closing, paymentDueDay: due)
    }

    /// Charges increase what you owe; payments, refunds and transfers in reduce it.
    func cardActivities() -> [CardActivity] {
        var activities: [CardActivity] = []
        if openingBalance < 0 {
            activities.append(CardActivity(date: openingBalanceDate, amount: -openingBalance, kind: .charge))
        } else if openingBalance > 0 {
            activities.append(CardActivity(date: openingBalanceDate, amount: openingBalance, kind: .credit))
        }
        for tx in transactions ?? [] {
            switch tx.kind {
            case .expense, .transfer:
                activities.append(CardActivity(date: tx.date, amount: tx.baseAmount, kind: .charge))
            case .income:
                activities.append(CardActivity(date: tx.date, amount: tx.baseAmount, kind: .credit))
            }
        }
        for tx in incomingTransfers ?? [] where tx.kind == .transfer {
            activities.append(CardActivity(date: tx.date, amount: tx.baseAmount, kind: .credit))
        }
        return activities.sorted { $0.date < $1.date }
    }

    func creditCardSplit(asOf date: Date = .now, calendar: Calendar = .current) -> CardBalanceSplit? {
        guard let schedule = creditCardSchedule else { return nil }
        return CreditCardCycleCalculator(schedule: schedule, calendar: calendar).split(
            activities: cardActivities(),
            creditLimit: creditLimit,
            asOf: date,
            currencyCode: baseCurrencyCode
        )
    }
}
