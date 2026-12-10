import SwiftData
import SwiftUI

/// Record a repayment (either way) or a further loan on an existing IOU.
struct IOUActivitySheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let iou: FinancialAccount
    let activity: IOUActivity

    @State private var amountText = ""
    @State private var date = Date.now
    @State private var note = ""
    @State private var moneyAccount: FinancialAccount?
    @State private var errorMessage: String?
    @FocusState private var amountFocused: Bool

    init(iou: FinancialAccount, activity: IOUActivity) {
        self.iou = iou
        self.activity = activity
        let accounts = (iou.space?.activeAccounts ?? []).filter { $0.accountType != .loanReceivable }
        _moneyAccount = State(initialValue: accounts.first { $0.accountType == .debitCard }
            ?? accounts.first { $0.accountType == .cashWallet }
            ?? accounts.first)
    }

    private var code: String { iou.baseCurrencyCode }
    private var outstanding: Decimal { abs(iou.balance()) }
    private var amount: Decimal? { AmountTextParser.positiveAmount(from: amountText, currencyCode: code) }

    private var moneyAccounts: [FinancialAccount] {
        (iou.space?.activeAccounts ?? []).filter { $0.accountType != .loanReceivable }
    }

    private var validationMessage: String? {
        guard let amount else { return "Enter an amount." }
        if moneyAccount == nil { return "Choose an account." }
        if activity.isRepayment, amount > outstanding {
            return "That's more than the \(outstanding.formattedCurrency(code)) outstanding."
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(code).foregroundStyle(.secondary)
                        TextField("Amount", text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.title2.weight(.semibold))
                            .focused($amountFocused)
                    }
                    if activity.isRepayment, outstanding > 0 {
                        Button("Full amount: \(outstanding.formattedCurrency(code))") {
                            amountText = outstanding.description
                        }
                        .font(.footnote)
                    }
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    Picker(activity.accountLabel, selection: $moneyAccount) {
                        ForEach(moneyAccounts) { account in
                            Label(account.name, systemImage: account.accountType.systemImage).tag(Optional(account))
                        }
                    }
                } footer: {
                    if let amount, validationMessage == nil {
                        let remaining = remainingAfter(amount)
                        Text(remaining == 0 ? "This settles it. 🎉" : "Afterwards: \(abs(remaining).formattedCurrency(code)) \(remaining > 0 ? "owed to you" : "you owe").")
                    } else if let validationMessage, !amountText.isEmpty {
                        Text(validationMessage)
                    }
                }
                Section("Note") {
                    TextField("Optional", text: $note)
                }
            }
            .navigationTitle(activity.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(validationMessage != nil)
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

    /// Signed IOU balance after this activity (+ they owe you).
    private func remainingAfter(_ amount: Decimal) -> Decimal {
        iou.balance() + (activity.movesMoneyIntoIOU ? amount : -amount)
    }

    private func save() {
        guard validationMessage == nil, let amount, let moneyAccount else { return }
        do {
            try IOUEngine.record(activity, amount: amount, on: iou, moneyAccount: moneyAccount, date: date,
                                 note: note.trimmingCharacters(in: .whitespacesAndNewlines), in: modelContext)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
