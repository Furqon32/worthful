import SwiftData
import SwiftUI

struct IOURow: View {
    let iou: FinancialAccount
    var now: Date = .now

    var body: some View {
        let code = iou.baseCurrencyCode
        let balance = iou.balance()
        let person = iou.counterpartyName.isEmpty ? iou.name : iou.counterpartyName
        let tint: Color = balance > 0 ? .green : (balance < 0 ? .orange : .secondary)

        HStack(spacing: 12) {
            Text(String(person.prefix(1)).uppercased())
                .font(.headline)
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.15), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(person).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(subtitle(balance: balance))
                    .font(.caption)
                    .foregroundStyle(isOverdue(balance: balance) ? Color.red : Color.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(abs(balance).formattedCurrency(code))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                Text(balance > 0 ? "owes you" : (balance < 0 ? "you owe" : "settled"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func isOverdue(balance: Decimal) -> Bool {
        guard balance != 0, let settleBy = iou.settleByDate else { return false }
        return Calendar.current.startOfDay(for: settleBy) < Calendar.current.startOfDay(for: now)
    }

    private func subtitle(balance: Decimal) -> String {
        if balance == 0 { return "All settled" }
        guard let settleBy = iou.settleByDate else { return "No due date" }
        let days = Calendar.current.days(from: now, to: settleBy)
        if days < 0 { return "Overdue by \(-days) day\(days == -1 ? "" : "s")" }
        if days == 0 { return "Due today" }
        return "Due \(settleBy.formatted(.dateTime.day().month(.abbreviated)))"
    }
}

struct IOUListView: View {
    let space: Space
    @State private var isCreating = false
    @State private var showSettled = false

    var body: some View {
        let all = IOUEngine.ious(in: space)
        let owedToYou = all.filter { $0.balance() > 0 }
        let youOwe = all.filter { $0.balance() < 0 }
        let settled = all.filter { $0.balance() == 0 }
        let summary = IOUEngine.summary(in: space)
        let code = space.baseCurrencyCode

        List {
            if !all.isEmpty {
                Section {
                    HStack {
                        summaryTile("Owed to you", summary.owedToYou.formattedCurrency(code), tint: .green)
                        Divider()
                        summaryTile("You owe", summary.youOwe.formattedCurrency(code), tint: .orange)
                    }
                    .padding(.vertical, 4)
                    if summary.overdueCount > 0 {
                        Label("\(summary.overdueCount) past the agreed date", systemImage: "exclamationmark.circle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            if !owedToYou.isEmpty {
                Section("They Owe You") {
                    ForEach(owedToYou) { iou in
                        NavigationLink { IOUDetailView(iou: iou) } label: { IOURow(iou: iou) }
                    }
                }
            }
            if !youOwe.isEmpty {
                Section("You Owe") {
                    ForEach(youOwe) { iou in
                        NavigationLink { IOUDetailView(iou: iou) } label: { IOURow(iou: iou) }
                    }
                }
            }
            if !settled.isEmpty {
                Section {
                    DisclosureGroup("Settled (\(settled.count))", isExpanded: $showSettled) {
                        ForEach(settled) { iou in
                            NavigationLink { IOUDetailView(iou: iou) } label: { IOURow(iou: iou) }
                        }
                    }
                }
            }
        }
        .overlay {
            if all.isEmpty {
                ContentUnavailableView {
                    Label("No IOUs", systemImage: "arrow.left.arrow.right.circle")
                } description: {
                    Text("Track money you've lent to or borrowed from friends and family. It moves between accounts, so it never counts as spending.")
                } actions: {
                    Button("Add IOU") { isCreating = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("IOUs")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add IOU", systemImage: "plus") { isCreating = true }
            }
        }
        .sheet(isPresented: $isCreating) {
            IOUEditor(space: space)
        }
    }

    private func summaryTile(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
