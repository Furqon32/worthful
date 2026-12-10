import SwiftData
import SwiftUI

struct IOUDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let iou: FinancialAccount

    @State private var activity: IOUActivity?
    @State private var isEditingDetails = false
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?

    private var person: String {
        iou.counterpartyName.isEmpty ? iou.name : iou.counterpartyName
    }

    // The body is split into small pieces so the Swift type checker stays fast.
    var body: some View {
        content
            .navigationTitle(person)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { moreMenu }
            .sheet(item: $activity) { activity in
                IOUActivitySheet(iou: iou, activity: activity)
            }
            .sheet(isPresented: $isEditingDetails) {
                IOUDetailsEditor(iou: iou)
            }
            .confirmationDialog("Delete this IOU?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete IOU", role: .destructive) {
                    modelContext.delete(iou)
                    save()
                    dismiss()
                }
            } message: {
                Text("Its history is deleted too, which changes the balances of the accounts the money moved through. Archive it instead to keep the history.")
            }
            .alert("Something Went Wrong", isPresented: isShowingError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private var content: some View {
        let code = iou.baseCurrencyCode
        let balance = iou.balance()
        let history: [IOUHistoryEntry] = IOUEngine.history(of: iou).reversed()
        return List {
            Section {
                IOUBalanceHeader(iou: iou, person: person, balance: balance, currencyCode: code)
                actionButtons
            }
            Section {
                if history.isEmpty {
                    Text("Nothing recorded yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(history) { entry in
                        IOUHistoryRow(entry: entry, currencyCode: code)
                    }
                }
            } header: {
                Text("History")
            } footer: {
                Text("+ means they owe you more (or you owe less). Repayments are transfers, so they don't count as income or spending.")
            }
        }
    }

    private var actionButtons: some View {
        let actions = IOUEngine.availableActivities(for: iou)
        let primary = actions.first
        return HStack(spacing: 10) {
            ForEach(actions) { action in
                IOUActionButton(action: action, isPrimary: action == primary) {
                    activity = action
                }
            }
        }
        .controlSize(.large)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    private var isShowingError: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    @ToolbarContentBuilder
    private var moreMenu: some ToolbarContent {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Edit Details", systemImage: "pencil") { isEditingDetails = true }
                    Button(iou.isArchived ? "Unarchive" : "Archive", systemImage: "archivebox") {
                        iou.isArchived.toggle()
                        save()
                        if iou.isArchived { dismiss() }
                    }
                    Divider()
                    Button("Delete IOU", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
    }

    private func save() {
        do {
            try modelContext.save()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// The big "X owes you" amount at the top of an IOU.
private struct IOUBalanceHeader: View {
    let iou: FinancialAccount
    let person: String
    let balance: Decimal
    let currencyCode: String

    private var headline: String {
        if balance > 0 { return "\(person) owes you" }
        if balance < 0 { return "You owe \(person)" }
        return "All settled with \(person)"
    }

    private var amountColor: Color {
        if balance > 0 { return .green }
        if balance < 0 { return .orange }
        return .primary
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(headline)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(abs(balance).formattedCurrency(currencyCode))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(amountColor)
            if let settleBy = iou.settleByDate, balance != 0 {
                Text("Agreed to settle by \(settleBy.formatted(date: .abbreviated, time: .omitted))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !iou.notes.isEmpty {
                Text(iou.notes)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

private struct IOUActionButton: View {
    let action: IOUActivity
    let isPrimary: Bool
    let onTap: () -> Void

    var body: some View {
        if isPrimary {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    private var button: some View {
        Button(action: onTap) {
            Label(action.title, systemImage: action.systemImage)
                .frame(maxWidth: .infinity)
        }
    }
}

private struct IOUHistoryRow: View {
    let entry: IOUHistoryEntry
    let currencyCode: String

    private var subtitle: String {
        let date = entry.date.formatted(date: .abbreviated, time: .omitted)
        return entry.note.isEmpty ? date : "\(date) · \(entry.note)"
    }

    private var changeText: String {
        let sign = entry.change > 0 ? "+" : ""
        return sign + entry.change.formattedCurrency(currencyCode)
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.subheadline).lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(changeText)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                Text("Balance \(entry.balanceAfter.formattedCurrency(currencyCode))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}

/// Edit the person, due date and note of an existing IOU (amounts change only through activity).
struct IOUDetailsEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let iou: FinancialAccount

    @State private var person: String
    @State private var hasSettleBy: Bool
    @State private var settleBy: Date
    @State private var note: String

    init(iou: FinancialAccount) {
        self.iou = iou
        _person = State(initialValue: iou.counterpartyName)
        _hasSettleBy = State(initialValue: iou.settleByDate != nil)
        _settleBy = State(initialValue: iou.settleByDate ?? Calendar.current.addingDays(30, to: .now))
        _note = State(initialValue: iou.notes)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $person).textInputAutocapitalization(.words)
                Toggle("Settle-by date", isOn: $hasSettleBy)
                if hasSettleBy {
                    DatePicker("Settle by", selection: $settleBy, displayedComponents: .date)
                }
                TextField("Note", text: $note, axis: .vertical).lineLimit(1...4)
            }
            .navigationTitle("Edit IOU")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let trimmed = person.trimmingCharacters(in: .whitespacesAndNewlines)
                        let oldPerson = iou.counterpartyName
                        iou.counterpartyName = trimmed
                        if !oldPerson.isEmpty, iou.name.hasSuffix(oldPerson) {
                            iou.name = String(iou.name.dropLast(oldPerson.count)) + trimmed
                        }
                        iou.settleByDate = hasSettleBy ? Calendar.current.startOfDay(for: settleBy) : nil
                        iou.notes = note.trimmingCharacters(in: .whitespacesAndNewlines)
                        try? modelContext.save()
                        dismiss()
                    }
                    .disabled(person.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
