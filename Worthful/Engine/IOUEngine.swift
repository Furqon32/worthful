import Foundation
import SwiftData

/// IOUs are `.loanReceivable` accounts. Positive balance = they owe you; negative = you owe them.
/// Money moving between an IOU and a real account is recorded as a transfer, so it never counts as spending.
enum IOUDirection: String, CaseIterable, Identifiable, Sendable {
    case lent
    case borrowed

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .lent: "I lent"
        case .borrowed: "I borrowed"
        }
    }
}

enum IOUActivity: String, CaseIterable, Identifiable, Sendable {
    /// They pay you back (balance moves down toward 0).
    case repaymentReceived
    /// You pay them back (balance moves up toward 0).
    case repaymentMade
    /// You lend them more.
    case lendMore
    /// You borrow more from them.
    case borrowMore

    var id: String { rawValue }

    var title: String {
        switch self {
        case .repaymentReceived: "They Paid Me"
        case .repaymentMade: "I Paid Them"
        case .lendMore: "Lend More"
        case .borrowMore: "Borrow More"
        }
    }

    var systemImage: String {
        switch self {
        case .repaymentReceived: "arrow.down.circle.fill"
        case .repaymentMade: "arrow.up.circle.fill"
        case .lendMore: "arrow.up.right.circle"
        case .borrowMore: "arrow.down.left.circle"
        }
    }

    /// True when money leaves your account and goes into the IOU.
    var movesMoneyIntoIOU: Bool { self == .repaymentMade || self == .lendMore }

    var isRepayment: Bool { self == .repaymentReceived || self == .repaymentMade }

    /// Label for the real account the money moves to/from.
    var accountLabel: String { movesMoneyIntoIOU ? "Paid from" : "Received into" }
}

struct IOUHistoryEntry: Identifiable, Hashable {
    let id: String
    let date: Date
    let title: String
    let note: String
    /// Effect on the IOU balance (+ they owe more / you owe less).
    let change: Decimal
    let balanceAfter: Decimal
}

struct IOUSummary: Hashable, Sendable {
    let owedToYou: Decimal
    let youOwe: Decimal
    let overdueCount: Int
    let openCount: Int
}

@MainActor
enum IOUEngine {
    static func ious(in space: Space, includeArchived: Bool = false) -> [FinancialAccount] {
        (space.accounts ?? [])
            .filter { $0.accountType == .loanReceivable && (includeArchived || !$0.isArchived) }
            .sorted { abs($0.balance()) > abs($1.balance()) }
    }

    static func summary(in space: Space, asOf: Date = .now, calendar: Calendar = .current) -> IOUSummary {
        let today = calendar.startOfDay(for: asOf)
        var owed: Decimal = 0
        var owing: Decimal = 0
        var overdue = 0
        var open = 0
        for iou in ious(in: space) {
            let balance = iou.balance()
            if balance > 0 { owed += balance }
            if balance < 0 { owing += -balance }
            if balance != 0 {
                open += 1
                if let settleBy = iou.settleByDate, calendar.startOfDay(for: settleBy) < today { overdue += 1 }
            }
        }
        return IOUSummary(owedToYou: owed, youOwe: owing, overdueCount: overdue, openCount: open)
    }

    /// Creates an IOU. With `moneyAccount`, the money is moved as a transfer; without it,
    /// the IOU starts with an opening balance (useful for debts that predate the app).
    @discardableResult
    static func create(
        person: String,
        direction: IOUDirection,
        amount: Decimal,
        date: Date,
        moneyAccount: FinancialAccount?,
        settleBy: Date?,
        note: String,
        in space: Space,
        context: ModelContext
    ) throws -> FinancialAccount {
        let trimmed = person.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = direction == .lent ? "Lent to \(trimmed)" : "Borrowed from \(trimmed)"
        let value = MoneyMath.round(abs(amount), currencyCode: space.baseCurrencyCode)

        let iou = FinancialAccount(
            name: name,
            accountType: .loanReceivable,
            openingBalance: 0,
            openingBalanceDate: date,
            sortOrder: (space.accounts ?? []).count
        )
        context.insert(iou)
        iou.space = space
        iou.counterpartyName = trimmed
        iou.settleByDate = settleBy
        iou.notes = note

        if let moneyAccount {
            Ledger.record(
                .transfer,
                amount: value,
                date: date,
                merchant: name,
                note: note,
                account: direction == .lent ? moneyAccount : iou,
                transferTo: direction == .lent ? iou : moneyAccount,
                in: context
            )
        } else {
            iou.openingBalance = direction == .lent ? value : -value
        }

        try context.save()
        return iou
    }

    /// Records a repayment or a further loan as a transfer between the IOU and a real account.
    @discardableResult
    static func record(
        _ activity: IOUActivity,
        amount: Decimal,
        on iou: FinancialAccount,
        moneyAccount: FinancialAccount,
        date: Date,
        note: String = "",
        in context: ModelContext
    ) throws -> Transaction {
        let person = iou.counterpartyName.isEmpty ? iou.name : iou.counterpartyName
        let title: String = switch activity {
        case .repaymentReceived: "Repayment from \(person)"
        case .repaymentMade: "Repayment to \(person)"
        case .lendMore: "Lent to \(person)"
        case .borrowMore: "Borrowed from \(person)"
        }
        let transaction = Ledger.record(
            .transfer,
            amount: abs(amount),
            date: date,
            merchant: title,
            note: note,
            account: activity.movesMoneyIntoIOU ? moneyAccount : iou,
            transferTo: activity.movesMoneyIntoIOU ? iou : moneyAccount,
            in: context
        )
        try context.save()
        return transaction
    }

    /// Actions that make sense for the current balance (repayment first).
    static func availableActivities(for iou: FinancialAccount) -> [IOUActivity] {
        let balance = iou.balance()
        if balance > 0 { return [.repaymentReceived, .lendMore] }
        if balance < 0 { return [.repaymentMade, .borrowMore] }
        return [.lendMore, .borrowMore]
    }

    /// Full history with running balance, oldest first.
    static func history(of iou: FinancialAccount) -> [IOUHistoryEntry] {
        struct Movement {
            let id: String
            let date: Date
            let title: String
            let note: String
            let change: Decimal
        }

        var movements: [Movement] = []
        for tx in iou.transactions ?? [] {
            let change: Decimal = tx.kind == .income ? tx.baseAmount : -tx.baseAmount
            movements.append(Movement(id: tx.uuid.uuidString, date: tx.date, title: tx.merchant, note: tx.note, change: change))
        }
        for tx in iou.incomingTransfers ?? [] where tx.kind == .transfer {
            movements.append(Movement(id: tx.uuid.uuidString, date: tx.date, title: tx.merchant, note: tx.note, change: tx.baseAmount))
        }
        movements.sort { $0.date < $1.date }

        var entries: [IOUHistoryEntry] = []
        var running = iou.openingBalance
        if iou.openingBalance != 0 {
            entries.append(IOUHistoryEntry(
                id: "opening-\(iou.uuid.uuidString)",
                date: iou.openingBalanceDate,
                title: "Starting balance",
                note: "",
                change: iou.openingBalance,
                balanceAfter: running
            ))
        }
        for movement in movements {
            running += movement.change
            entries.append(IOUHistoryEntry(
                id: movement.id,
                date: movement.date,
                title: movement.title.isEmpty ? "Transfer" : movement.title,
                note: movement.note,
                change: movement.change,
                balanceAfter: running
            ))
        }
        return entries
    }
}
