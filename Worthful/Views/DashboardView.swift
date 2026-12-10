import SwiftData
import SwiftUI

enum DashboardDestination: String, CaseIterable, Identifiable, Hashable {
    case netWorth
    case investments
    case bills
    case goals
    case ious

    var id: String { rawValue }

    var title: String {
        switch self {
        case .netWorth: "Net Worth"
        case .investments: "Investments"
        case .bills: "Recurring Bills"
        case .goals: "Goals"
        case .ious: "IOUs"
        }
    }

    var systemImage: String {
        switch self {
        case .netWorth: "chart.line.uptrend.xyaxis"
        case .investments: "chart.pie"
        case .bills: "calendar.badge.clock"
        case .goals: "target"
        case .ious: "arrow.left.arrow.right.circle"
        }
    }
}

/// The app's home screen: payday ring, spending pace, budgets, cards, net worth, goals and
/// recent activity for the selected Space. Switch Spaces from the navigation title menu.
struct DashboardView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Space.sortOrder) private var spaces: [Space]

    @AppStorage("worthful.selectedSpaceID") private var selectedSpaceIDRaw: String = ""
    @State private var now = Date.now
    @State private var quickAddKind: TransactionKind?
    @State private var destination: DashboardDestination?

    private var currentSpace: Space? {
        spaces.first { $0.uuid.uuidString == selectedSpaceIDRaw } ?? spaces.first
    }

    var body: some View {
        NavigationStack {
            Group {
                if let space = currentSpace {
                    DashboardContent(space: space, now: now)
                } else {
                    ContentUnavailableView("Setting Up", systemImage: "hourglass", description: Text("Preparing your first Space…"))
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(currentSpace?.name ?? "Worthful")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarTitleMenu {
                Picker("Space", selection: $selectedSpaceIDRaw) {
                    ForEach(spaces) { space in
                        Label("\(space.name) · \(space.baseCurrencyCode)", systemImage: space.symbolName)
                            .tag(space.uuid.uuidString)
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if currentSpace != nil {
                    addButton
                }
            }
            .sheet(item: $quickAddKind, onDismiss: { now = .now }) { kind in
                if let space = currentSpace {
                    QuickAddExpenseSheet(space: space, initialKind: kind)
                }
            }
            .toolbar {
                if let space = currentSpace {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            ForEach(DashboardDestination.allCases) { destination in
                                Button(destination.title, systemImage: destination.systemImage) {
                                    self.destination = destination
                                }
                            }
                        } label: {
                            Label("More", systemImage: "square.grid.2x2")
                        }
                        .onChange(of: space.uuid) { destination = nil }
                    }
                }
            }
            .navigationDestination(item: $destination) { destination in
                if let space = currentSpace {
                    switch destination {
                    case .netWorth: NetWorthView(space: space)
                    case .investments: HoldingsListView(space: space)
                    case .bills: BillsListView(space: space)
                    case .goals: GoalsListView(space: space)
                    case .ious: IOUListView(space: space)
                    }
                }
            }
            .task {
                SampleDataSeeder.seedIfNeeded(in: modelContext)
                await BillsMaintenance.run(in: modelContext)
                BackgroundRefresh.schedule()
                now = .now
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task {
                    await BillsMaintenance.run(in: modelContext)
                    now = .now
                }
            }
        }
    }

    /// Tap: add an expense. Long-press: income or transfer.
    private var addButton: some View {
        Menu {
            Button("Transfer", systemImage: "arrow.left.arrow.right") { quickAddKind = .transfer }
            Button("Income", systemImage: "arrow.down.circle") { quickAddKind = .income }
            Button("Expense", systemImage: "arrow.up.circle") { quickAddKind = .expense }
        } label: {
            Image(systemName: "plus")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(Color.accentColor, in: Circle())
                .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
        } primaryAction: {
            quickAddKind = .expense
        }
        .padding(20)
        .accessibilityLabel("Add transaction")
        .accessibilityHint("Long-press for income or transfer")
    }
}

private struct DashboardContent: View {
    @Environment(\.modelContext) private var modelContext
    let space: Space
    let now: Date

    var body: some View {
        let snapshot = SpaceBudgetEngine.snapshot(for: space, asOf: now)
        let code = space.baseCurrencyCode
        let allTransactions = space.transactions ?? []
        let reviewCount = allTransactions.filter(\.needsReview).count
        let recent = Array(allTransactions.sorted { $0.date > $1.date }.prefix(8))
        let cards: [CreditCardSummary] = space.activeAccounts.compactMap { account in
            account.creditCardSplit(asOf: now).map { CreditCardSummary(account: account, split: $0) }
        }

        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 6) {
                    PaydayRingView(snapshot: snapshot)
                    Text("\(snapshot.cycle.start.formatted(.dateTime.day().month(.abbreviated))) – \(snapshot.cycleLastDay.formatted(.dateTime.day().month(.abbreviated)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)

                if reviewCount > 0 {
                    NavigationLink {
                        NeedsReviewListView(space: space)
                    } label: {
                        NeedsReviewBanner(count: reviewCount)
                    }
                    .buttonStyle(.plain)
                }

                CycleSummaryRow(snapshot: snapshot)

                DashboardCard("Spending Pace", systemImage: "waveform.path.ecg") {
                    SpendingTrendChart(pace: snapshot.pace, currencyCode: code, cycleEnd: snapshot.cycleLastDay)
                }

                UpcomingBillsCard(space: space, snapshot: snapshot, now: now)

                CategoryBudgetsCard(statuses: snapshot.categories, currencyCode: code)

                if !cards.isEmpty {
                    CreditCardsCard(cards: cards, currencyCode: code)
                }

                NetWorthCard(space: space, asOf: now)

                GoalsStrip(space: space)

                IOUsCard(space: space, now: now)

                RecentTransactionsCard(transactions: recent, baseCurrencyCode: code) { transaction in
                    modelContext.delete(transaction)
                    try? modelContext.save()
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 96) // room for the floating + button
        }
    }
}
