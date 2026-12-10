import SwiftData
import SwiftUI

/// Dashboard card: bills due before next payday (plus anything overdue), with one-tap Pay.
struct UpcomingBillsCard: View {
    @Environment(\.modelContext) private var modelContext
    let space: Space
    let snapshot: SpaceBudgetSnapshot
    let now: Date

    private static let visibleCount = 4

    var body: some View {
        let bills = RecurringBillsEngine.upcoming(in: space, from: now, through: snapshot.cycleLastDay, includeOverdue: true)
        let code = space.baseCurrencyCode

        DashboardCard("Before Payday", systemImage: "calendar.badge.clock") {
            NavigationLink("All") {
                BillsListView(space: space)
            }
            .font(.subheadline)
        } content: {
            if bills.isEmpty {
                Text((space.recurringRules ?? []).isEmpty
                     ? "Add rent, subscriptions and salary under All to plan ahead."
                     : "Nothing else due before payday.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if snapshot.committedBills > 0 {
                        Text("\(snapshot.committedBills.formattedCurrency(code)) set aside from safe-to-spend")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(bills.prefix(Self.visibleCount)) { bill in
                        BillRow(
                            rule: bill.rule,
                            dueDate: bill.dueDate,
                            asOf: now,
                            onPay: bill.isNext && !bill.rule.autoPost ? { pay(bill.rule) } : nil
                        )
                    }
                    if bills.count > Self.visibleCount {
                        Text("+\(bills.count - Self.visibleCount) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func pay(_ rule: RecurringRule) {
        _ = try? RecurringBillsEngine.markNextPaid(rule, in: modelContext)
        Task { await BillsMaintenance.refreshReminders(in: modelContext) }
    }
}
