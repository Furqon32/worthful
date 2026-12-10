import SwiftData
import SwiftUI

/// Creates a new IOU: who, which direction, how much, and whether real money moved.
struct IOUEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let space: Space

    @State private var person = ""
    @State private var direction: IOUDirection = .lent
    @State private var amountText = ""
    @State private var date = Date.now
    @State private var movedMoney = true
    @State private var moneyAccount: FinancialAccount?
    @State private var hasSettleBy = false
    @State private var settleBy = Calendar.current.addingDays(30, to: .now)
    @State private var note = ""
    @State private var errorMessage: String?

    init(space: Space) {
        self.space = space
        let accounts = space.activeAccounts
        _moneyAccount = State(initialValue: accounts.first { $0.accountType == .debitCard }
            ?? accounts.first { $0.accountType == .cashWallet }
            ?? accounts.first { $0.accountType != .loanReceivable })
    }

    private var code: String { space.baseCurrencyCode }
    private var amount: Decimal? { AmountTextParser.positiveAmount(from: amountText, currencyCode: code) }
    private var moneyAccounts: [FinancialAccount] { space.activeAccounts.filter { $0.accountType != .loanReceivable } }

    private var isValid: Bool {
        !person.trimmingCharacters(in: .whitespaces).isEmpty && amount != nil && (!movedMoney || moneyAccount != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Direction", selection: $direction) {
                        ForEach(IOUDirection.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    TextField(direction == .lent ? "Who did you lend to?" : "Who did you borrow from?", text: $person)
                        .textInputAutocapitalization(.words)
                    HStack {
                        Text(code).foregroundStyle(.secondary)
                        TextField("Amount", text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.title3.weight(.semibold))
                    }
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                }

                Section {
                    Toggle(direction == .lent ? "Money left one of my accounts" : "Money came into one of my accounts", isOn: $movedMoney)
                    if movedMoney {
                        Picker(direction == .lent ? "Paid from" : "Received into", selection: $moneyAccount) {
                            ForEach(moneyAccounts) { account in
                                Label(account.name, systemImage: account.accountType.systemImage).tag(Optional(account))
                            }
                        }
                    }
                } footer: {
                    Text(movedMoney
                         ? "Recorded as a transfer, so your budget and safe-to-spend aren't affected."
                         : "Use this for an existing debt: the IOU starts with this balance and no account changes.")
                }

                Section {
                    Toggle("Settle-by date", isOn: $hasSettleBy)
                    if hasSettleBy {
                        DatePicker("Settle by", selection: $settleBy, in: date..., displayedComponents: .date)
                    }
                    TextField("What was it for? (optional)", text: $note, axis: .vertical)
                        .lineLimit(1...3)
                }
            }
            .navigationTitle("New IOU")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!isValid)
                }
            }
            .alert(
                "Couldn't Save",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func save() {
        guard isValid, let amount else { return }
        do {
            try IOUEngine.create(
                person: person,
                direction: direction,
                amount: amount,
                date: date,
                moneyAccount: movedMoney ? moneyAccount : nil,
                settleBy: hasSettleBy ? Calendar.current.startOfDay(for: settleBy) : nil,
                note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                in: space,
                context: modelContext
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
