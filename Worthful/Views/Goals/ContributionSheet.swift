import SwiftData
import SwiftUI

/// Add money to (or withdraw from) a goal, optionally moving it between real accounts.
struct ContributionSheet: View {
    enum Mode: String, Identifiable {
        case deposit
        case withdrawal

        var id: String { rawValue }
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let goal: SavingsGoal
    @State private var mode: Mode
    @State private var amountText = ""
    @State private var date = Date.now
    @State private var note = ""
    @State private var otherAccount: FinancialAccount?
    @State private var errorMessage: String?
    @FocusState private var amountFocused: Bool

    init(goal: SavingsGoal, mode: Mode) {
        self.goal = goal
        _mode = State(initialValue: mode)
        // Default "move money" partner: the first debit card or cash wallet that isn't the linked account.
        let linkedID = goal.linkedAccount?.persistentModelID
        let candidates = (goal.space?.activeAccounts ?? []).filter { $0.persistentModelID != linkedID }
        _otherAccount = State(initialValue: goal.linkedAccount == nil ? nil
            : candidates.first { $0.accountType == .debitCard } ?? candidates.first { $0.accountType == .cashWallet })
    }

    private var code: String { goal.baseCurrencyCode }

    private var amount: Decimal? {
        AmountTextParser.positiveAmount(from: amountText, currencyCode: code)
    }

    private var validationMessage: String? {
        guard let amount else { return "Enter an amount." }
        if mode == .withdrawal && amount > goal.currentAmount {
            return "You can withdraw up to \(goal.currentAmount.formattedCurrency(code))."
        }
        return nil
    }

    private var partnerAccounts: [FinancialAccount] {
        let linkedID = goal.linkedAccount?.persistentModelID
        return (goal.space?.activeAccounts ?? []).filter {
            $0.persistentModelID != linkedID && $0.accountType != .loanReceivable
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $mode) {
                        Text("Add Money").tag(Mode.deposit)
                        Text("Withdraw").tag(Mode.withdrawal)
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text(code).foregroundStyle(.secondary)
                        TextField("Amount", text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.title2.weight(.semibold))
                            .focused($amountFocused)
                    }
                    if mode == .deposit, goal.remainingAmount > 0 {
                        Button("Fill the remaining \(goal.remainingAmount.formattedCurrency(code))") {
                            amountText = goal.remainingAmount.description
                        }
                        .font(.footnote)
                    }
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                }

                Section {
                    if let linked = goal.linkedAccount {
                        Picker(mode == .deposit ? "Move from" : "Move to", selection: $otherAccount) {
                            Text("Don't move money").tag(FinancialAccount?.none)
                            ForEach(partnerAccounts) { account in
                                Label(account.name, systemImage: account.accountType.systemImage).tag(Optional(account))
                            }
                        }
                        if let otherAccount {
                            Text(mode == .deposit
                                 ? "Records a transfer from \(otherAccount.name) to \(linked.name)."
                                 : "Records a transfer from \(linked.name) to \(otherAccount.name).")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Link an account to this goal (Edit) to move real money when you save.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Accounts")
                }

                Section("Note") {
                    TextField("Optional", text: $note)
                }
            }
            .navigationTitle(goal.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(validationMessage != nil)
                }
                ToolbarItem(placement: .bottomBar) {
                    if let validationMessage, !amountText.isEmpty {
                        Text(validationMessage).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .onAppear { amountFocused = true }
            .alert(
                "Couldn't Save",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard validationMessage == nil, let amount else { return }
        do {
            try GoalsEngine.addContribution(
                to: goal,
                amount: mode == .deposit ? amount : -amount,
                date: date,
                note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                moveMoneyWith: otherAccount,
                in: modelContext
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
