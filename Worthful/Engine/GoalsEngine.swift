import Foundation
import SwiftData

@MainActor
enum GoalsEngine {
    /// Adds a deposit (positive `amount`) or withdrawal (negative).
    ///
    /// If `moveMoneyWith` is given and the goal has a linked account, a real transfer is recorded too:
    /// deposits move money from that account into the linked one, withdrawals move it back.
    @discardableResult
    static func addContribution(
        to goal: SavingsGoal,
        amount: Decimal,
        date: Date,
        note: String = "",
        moveMoneyWith otherAccount: FinancialAccount? = nil,
        in context: ModelContext
    ) throws -> GoalContribution {
        let code = goal.baseCurrencyCode
        let rounded = MoneyMath.round(amount, currencyCode: code)
        let contribution = GoalContribution(amount: rounded, date: date, note: note)
        context.insert(contribution)
        contribution.goal = goal

        if let otherAccount,
           let linked = goal.linkedAccount,
           otherAccount.persistentModelID != linked.persistentModelID,
           rounded != 0 {
            let isDeposit = rounded > 0
            contribution.transaction = Ledger.record(
                .transfer,
                amount: abs(rounded),
                date: date,
                merchant: isDeposit ? "Saved for \(goal.name)" : "Withdrew from \(goal.name)",
                note: note,
                account: isDeposit ? otherAccount : linked,
                transferTo: isDeposit ? linked : otherAccount,
                in: context
            )
        }

        try context.save()
        try updateCompletion(of: goal, in: context)
        return contribution
    }

    /// Deletes a contribution and the transfer it created (so account balances stay in sync).
    static func delete(_ contribution: GoalContribution, in context: ModelContext) throws {
        let goal = contribution.goal
        if let transaction = contribution.transaction {
            context.delete(transaction)
        }
        context.delete(contribution)
        try context.save()
        if let goal { try updateCompletion(of: goal, in: context) }
    }

    /// Keeps `completedAt` in step with the current amount.
    static func updateCompletion(of goal: SavingsGoal, in context: ModelContext, now: Date = .now) throws {
        if goal.isCompleted, goal.completedAt == nil {
            goal.completedAt = now
            try context.save()
        } else if !goal.isCompleted, goal.completedAt != nil {
            goal.completedAt = nil
            try context.save()
        }
    }
}
