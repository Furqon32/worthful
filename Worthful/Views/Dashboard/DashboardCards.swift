import SwiftData
import SwiftUI

// MARK: - Card container

struct DashboardCard<Content: View, Accessory: View>: View {
    let title: String
    let systemImage: String
    let accessory: () -> Accessory
    let content: () -> Content

    init(
        _ title: String,
        systemImage: String,
        @ViewBuilder accessory: @escaping () -> Accessory,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.accessory = accessory
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(title, systemImage: systemImage)
                    .font(.headline)
                Spacer()
                accessory()
            }
            content()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }
}

extension DashboardCard where Accessory == EmptyView {
    init(_ title: String, systemImage: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title, systemImage: systemImage, accessory: { EmptyView() }, content: content)
    }
}

// MARK: - Cycle summary

struct CycleSummaryRow: View {
    let snapshot: SpaceBudgetSnapshot

    var body: some View {
        let code = snapshot.currencyCode
        HStack(spacing: 10) {
            tile("Left this cycle", snapshot.safeToSpend.remainingInCycle.formattedCurrency(code),
                 color: snapshot.safeToSpend.isOverspent ? .red : .primary)
            tile("Daily allowance", snapshot.safeToSpend.dailyAllowance.formattedCurrency(code), color: .primary)
            tile("Income", snapshot.incomeInCycle.formattedCurrency(code), color: .green)
        }
    }

    private func tile(_ title: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Category budgets

struct CategoryBudgetsCard: View {
    let statuses: [CategoryBudgetStatus]
    let currencyCode: String
    @State private var showsAll = false

    private static let collapsedCount = 4

    /// Most-used first, so the categories that need attention are on top.
    private var sorted: [CategoryBudgetStatus] {
        statuses.sorted { $0.progress > $1.progress }
    }

    var body: some View {
        DashboardCard("Budgets", systemImage: "chart.bar.fill") {
            if statuses.count > Self.collapsedCount {
                Button(showsAll ? "Less" : "All \(statuses.count)") {
                    withAnimation(.snappy) { showsAll.toggle() }
                }
                .font(.subheadline)
            }
        } content: {
            if statuses.isEmpty {
                Text("Add expense categories with a budget to track them here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 14) {
                    ForEach(showsAll ? sorted : Array(sorted.prefix(Self.collapsedCount))) { status in
                        row(status)
                    }
                }
            }
        }
    }

    private func row(_ status: CategoryBudgetStatus) -> some View {
        let tint = status.isOverBudget ? Color.red : Color(hex: status.colorHex)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: status.symbolName)
                    .foregroundStyle(tint)
                    .frame(width: 22)
                Text(status.name).font(.subheadline.weight(.medium))
                Spacer()
                Text(status.isOverBudget
                     ? "\((status.spent - status.available).formattedCurrency(currencyCode)) over"
                     : "\(status.remaining.formattedCurrency(currencyCode)) left")
                    .font(.footnote.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(status.isOverBudget ? Color.red : Color.secondary)
            }
            ProgressView(value: min(1, max(0, status.progress.uiFraction)))
                .tint(tint)
            if status.rollover != 0 {
                Text("Includes \(status.rollover.formattedCurrency(currencyCode)) rollover")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Credit cards

struct CreditCardSummary: Identifiable {
    let account: FinancialAccount
    let split: CardBalanceSplit

    var id: PersistentIdentifier { account.persistentModelID }
}

struct CreditCardsCard: View {
    let cards: [CreditCardSummary]
    let currencyCode: String

    var body: some View {
        DashboardCard("Credit Cards", systemImage: "creditcard.fill") {
            VStack(spacing: 18) {
                ForEach(cards) { item in
                    row(item.account, item.split)
                }
            }
        }
    }

    private func row(_ account: FinancialAccount, _ split: CardBalanceSplit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.name).font(.subheadline.weight(.semibold))
                    if !account.cardLast4.isEmpty {
                        Text("•••• \(account.cardLast4)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                dueChip(split)
            }

            if let utilization = split.utilization {
                ProgressView(value: min(1, max(0, utilization.uiFraction)))
                    .tint(utilizationColor(utilization))
                HStack {
                    Text("\(utilization.formatted(.percent.precision(.fractionLength(0)))) of limit used")
                    Spacer()
                    if let available = split.availableCredit {
                        Text("\(available.formattedCurrency(currencyCode)) available")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                amountColumn("Billed", split.billed, emphasized: split.billed > 0)
                amountColumn("Unbilled", split.unbilled, emphasized: false)
                amountColumn("Total owed", max(0, split.totalOwed), emphasized: false)
            }
        }
    }

    private func amountColumn(_ title: String, _ amount: Decimal, emphasized: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(amount.formattedCurrency(currencyCode))
                .font(.subheadline.weight(emphasized ? .semibold : .regular))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func dueChip(_ split: CardBalanceSplit) -> some View {
        let (text, color): (String, Color) = {
            if split.billed == 0 { return ("Statement paid", .green) }
            if split.isOverdue { return ("Overdue \(-split.daysUntilDue)d", .red) }
            if split.daysUntilDue == 0 { return ("Due today", .orange) }
            return ("Due in \(split.daysUntilDue)d", split.daysUntilDue <= 3 ? .orange : .secondary)
        }()
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func utilizationColor(_ utilization: Decimal) -> Color {
        if utilization >= Decimal.money("0.7") { return .red }
        if utilization >= Decimal.money("0.3") { return .orange }
        return .green
    }
}

// MARK: - Net worth

struct NetWorthCard: View {
    let space: Space
    let asOf: Date

    var body: some View {
        let code = space.baseCurrencyCode
        let balances = space.activeAccounts.map { $0.balance(upTo: asOf) }
        let investments = space.totalHoldingsValue
        let assets = MoneyMath.sum(balances.filter { $0 > 0 }) + investments
        let liabilities = MoneyMath.sum(balances.filter { $0 < 0 })
        let total = space.netWorth(asOf: asOf)
        let change = NetWorthEngine.change(in: NetWorthEngine.series(for: space, range: .month, now: asOf), currencyCode: code)

        DashboardCard("Net Worth", systemImage: "chart.line.uptrend.xyaxis") {
            NavigationLink("Details") { NetWorthView(space: space) }
                .font(.subheadline)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(total.formattedCurrency(code))
                        .font(.system(.title, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(total < 0 ? Color.red : Color.primary)
                    Spacer()
                    if let change {
                        Text((change.amount >= 0 ? "▲ " : "▼ ") + abs(change.amount).formattedCurrency(code))
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(change.amount >= 0 ? Color.green : Color.red)
                            .accessibilityLabel("Change over the last month: \(change.amount.formattedCurrency(code))")
                    }
                }

                GeometryReader { proxy in
                    let gross = assets + abs(liabilities)
                    let assetShare = gross > 0 ? (assets / gross).uiFraction : 1
                    HStack(spacing: 2) {
                        Capsule().fill(Color.green).frame(width: max(4, proxy.size.width * assetShare))
                        Capsule().fill(Color.red.opacity(0.8))
                    }
                }
                .frame(height: 8)

                HStack {
                    metric("Assets", assets, color: .green)
                    metric("Liabilities", liabilities, color: .red)
                    metric("Investments", investments, color: .blue)
                }
            }
        }
    }

    private func metric(_ title: String, _ amount: Decimal, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Text(amount.formattedCurrency(space.baseCurrencyCode))
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Goals

struct GoalsStrip: View {
    let space: Space

    var body: some View {
        let code = space.baseCurrencyCode
        let goals = (space.goals ?? [])
            .filter { !$0.isArchived && !$0.isCompleted }
            .sorted { $0.progress > $1.progress }

        DashboardCard("Goals", systemImage: "target") {
            NavigationLink("All") { GoalsListView(space: space) }
                .font(.subheadline)
        } content: {
            if goals.isEmpty {
                Text("Set a savings goal to see how fast you're getting there.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(goals) { goal in
                            NavigationLink { GoalDetailView(goal: goal) } label: { tile(goal, code: code) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func tile(_ goal: SavingsGoal, code: String) -> some View {
        let projection = goal.projection()
        let tint = Color(hex: goal.colorHex)
        return VStack(alignment: .leading, spacing: 10) {
            ZStack {
                GoalRing(progress: goal.progress, tint: tint, lineWidth: 5)
                Image(systemName: goal.symbolName).font(.caption.weight(.semibold)).foregroundStyle(tint)
            }
            .frame(width: 40, height: 40)
            Text(goal.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text("\(goal.currentAmount.formattedCurrency(code)) of \(goal.targetAmount.formattedCurrency(code))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(projection.status.label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(projection.status.color)
        }
        .frame(width: 150, alignment: .leading)
        .padding(12)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - IOUs

struct IOUsCard: View {
    let space: Space
    let now: Date

    var body: some View {
        let code = space.baseCurrencyCode
        let summary = IOUEngine.summary(in: space, asOf: now)
        let open = IOUEngine.ious(in: space).filter { $0.balance() != 0 }

        DashboardCard("IOUs", systemImage: "arrow.left.arrow.right.circle") {
            NavigationLink("All") { IOUListView(space: space) }
                .font(.subheadline)
        } content: {
            if open.isEmpty {
                Text("No one owes anyone. Add an IOU when you lend or borrow money.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        amount("Owed to you", summary.owedToYou, code: code, tint: .green)
                        amount("You owe", summary.youOwe, code: code, tint: .orange)
                    }
                    ForEach(open.prefix(3)) { iou in
                        NavigationLink { IOUDetailView(iou: iou) } label: { IOURow(iou: iou, now: now) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func amount(_ title: String, _ value: Decimal, code: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value.formattedCurrency(code))
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(value > 0 ? tint : Color.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Recent transactions

struct TransactionRow: View {
    let transaction: Transaction
    let baseCurrencyCode: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                    if transaction.needsReview {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Needs review")
                    }
                    if transaction.source == .applePay {
                        Image(systemName: "applelogo")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Apple Pay")
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(signedAmount)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(transaction.kind == .income ? Color.green : Color.primary)
                if transaction.isForeignCurrency {
                    Text(transaction.amount.formattedCurrency(transaction.currencyCode))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        if !transaction.merchant.isEmpty { return transaction.merchant }
        if let category = transaction.category { return category.name }
        return transaction.kind == .transfer ? "Transfer" : "Transaction"
    }

    private var subtitle: String {
        var parts: [String] = []
        if transaction.kind == .transfer {
            parts.append("\(transaction.account?.name ?? "?") → \(transaction.transferToAccount?.name ?? "?")")
        } else {
            if let category = transaction.category { parts.append(category.name) }
            if let account = transaction.account { parts.append(account.name) }
        }
        parts.append(transaction.date.formatted(.relative(presentation: .named)))
        return parts.joined(separator: " · ")
    }

    private var signedAmount: String {
        let formatted = transaction.baseAmount.formattedCurrency(baseCurrencyCode)
        switch transaction.kind {
        case .expense: return "−" + formatted
        case .income: return "+" + formatted
        case .transfer: return formatted
        }
    }

    private var symbol: String {
        switch transaction.kind {
        case .transfer: return "arrow.left.arrow.right"
        case .income: return transaction.category?.symbolName ?? "arrow.down.circle"
        case .expense: return transaction.category?.symbolName ?? "questionmark.circle"
        }
    }

    private var tint: Color {
        if transaction.kind == .transfer { return .blue }
        guard let category = transaction.category else { return .gray }
        return Color(hex: category.colorHex)
    }
}

struct RecentTransactionsCard: View {
    let transactions: [Transaction]
    let baseCurrencyCode: String
    let onDelete: (Transaction) -> Void

    var body: some View {
        DashboardCard("Recent", systemImage: "clock.arrow.circlepath") {
            if transactions.isEmpty {
                Text("No transactions yet. Tap + to add one.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(transactions.enumerated()), id: \.element.persistentModelID) { index, transaction in
                        if index > 0 { Divider().padding(.leading, 48) }
                        TransactionRow(transaction: transaction, baseCurrencyCode: baseCurrencyCode)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                            .contextMenu {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    onDelete(transaction)
                                }
                            }
                    }
                }
            }
        }
    }
}

// MARK: - Needs review

struct NeedsReviewBanner: View {
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
            Text(count == 1 ? "1 transaction needs review" : "\(count) transactions need review")
                .font(.subheadline.weight(.medium))
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding()
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        .foregroundStyle(Color.primary)
    }
}

/// Transactions flagged by Apple Pay logging (unmatched card, unknown FX rate, no category).
struct NeedsReviewListView: View {
    @Environment(\.modelContext) private var modelContext
    let space: Space

    private var flagged: [Transaction] {
        (space.transactions ?? []).filter(\.needsReview).sorted { $0.date > $1.date }
    }

    var body: some View {
        List {
            if flagged.isEmpty {
                ContentUnavailableView("All Reviewed", systemImage: "checkmark.circle", description: Text("Nothing needs your attention."))
            }
            ForEach(flagged) { transaction in
                TransactionRow(transaction: transaction, baseCurrencyCode: space.baseCurrencyCode)
                    .swipeActions(edge: .leading) {
                        Button("Reviewed", systemImage: "checkmark") {
                            transaction.needsReview = false
                            try? modelContext.save()
                        }
                        .tint(.green)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            modelContext.delete(transaction)
                            try? modelContext.save()
                        }
                    }
            }
        }
        .navigationTitle("Needs Review")
        .toolbar {
            if !flagged.isEmpty {
                Button("Mark All Reviewed") {
                    for transaction in flagged { transaction.needsReview = false }
                    try? modelContext.save()
                }
            }
        }
    }
}
