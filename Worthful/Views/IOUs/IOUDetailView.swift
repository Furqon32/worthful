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

    var body: some View {
        let code = iou.baseCurrencyCode
        let balance = iou.balance()
        let person = iou.counterpartyName.isEmpty ? iou.name : iou.counterpartyName
        let history = IOUEngine.history(of: iou)

        List {
            Section {
                VStack(spacing: 6) {
                    Text(balance > 0 ? "\(person) owes you" : (balance < 0 ? "You owe \(person)" : "All settled with \(person)"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(abs(balance).formattedCurrency(code))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(balance > 0 ? Color.green : (balance < 0 ? Color.orange : Color.primary))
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

                let actions = IOUEngine.availableActivities(for: iou)
                HStack(spacing: 10) {
                    ForEach(actions) { action in
                        let button = Button {
                            activity = action
                        } label: {
                            Label(action.title, systemImage: action.systemImage)
                                .frame(maxWidth: .infinity)
                        }
                        if action == actions.first {
                            button.buttonStyle(.borderedProminent)
                        } else {
                            button.buttonStyle(.bordered)
                        }
                    }
                }
                .controlSize(.large)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section("History") {
                if history.isEmpty {
                    Text("Nothing recorded yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(history.reversed()) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title).font(.subheadline).lineLimit(1)
                                Text(entry.date.formatted(date: .abbreviated, time: .omitted)
                                     + (entry.note.isEmpty ? "" : " · \(entry.note)"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text((entry.change > 0 ? "+" : "") + entry.change.formattedCurrency(code))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                Text("Balance \(entry.balanceAfter.formattedCurrency(code))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            } footer: {
                Text("+ means they owe you more (or you owe less). Repayments are transfers, so they don't count as income or spending.")
            }
        }
        .navigationTitle(person)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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
        .alert(
            "Something Went Wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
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
