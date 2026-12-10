import SwiftData
import SwiftUI

struct GoalEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let space: Space
    let goal: SavingsGoal?

    @State private var name: String
    @State private var symbolName: String
    @State private var colorHex: String
    @State private var targetText: String
    @State private var startingText: String
    @State private var hasTargetDate: Bool
    @State private var targetDate: Date
    @State private var linkedAccount: FinancialAccount?
    @State private var errorMessage: String?

    static let symbols = [
        "target", "cross.case", "house", "car", "airplane", "graduationcap", "laptopcomputer", "iphone",
        "gift", "heart", "figure.2.and.child.holdinghands", "ring", "pawprint", "bicycle", "camera", "sparkles"
    ]
    static let colors = ["#0A84FF", "#30D158", "#FF9F0A", "#FF375F", "#BF5AF2", "#64D2FF", "#FFD60A", "#AC8E68"]

    init(space: Space, goal: SavingsGoal?) {
        self.space = space
        self.goal = goal
        let calendar = Calendar.current
        _name = State(initialValue: goal?.name ?? "")
        _symbolName = State(initialValue: goal?.symbolName ?? "target")
        _colorHex = State(initialValue: goal?.colorHex ?? "#0A84FF")
        _targetText = State(initialValue: goal.map { $0.targetAmount.description } ?? "")
        _startingText = State(initialValue: goal.map { $0.savedAmount == 0 ? "" : $0.savedAmount.description } ?? "")
        _hasTargetDate = State(initialValue: goal?.targetDate != nil || goal == nil)
        _targetDate = State(initialValue: goal?.targetDate
            ?? calendar.date(byAdding: .month, value: 12, to: .now) ?? .now)
        _linkedAccount = State(initialValue: goal?.linkedAccount)
    }

    private var code: String { space.baseCurrencyCode }
    private var target: Decimal? { AmountTextParser.positiveAmount(from: targetText, currencyCode: code) }
    private var starting: Decimal {
        startingText.trimmingCharacters(in: .whitespaces).isEmpty
            ? 0 : (AmountTextParser.positiveAmount(from: startingText, currencyCode: code) ?? 0)
    }

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && target != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: symbolName)
                            .font(.title2)
                            .foregroundStyle(Color(hex: colorHex))
                            .frame(width: 48, height: 48)
                            .background(Color(hex: colorHex).opacity(0.15), in: Circle())
                        TextField("Goal name", text: $name)
                            .font(.title3.weight(.semibold))
                            .textInputAutocapitalization(.words)
                    }
                }

                Section("Amounts") {
                    LabeledContent("Target") {
                        TextField(code, text: $targetText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Already saved") {
                        TextField("0", text: $startingText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                }

                Section {
                    Toggle("Target date", isOn: $hasTargetDate)
                    if hasTargetDate {
                        DatePicker("Reach by", selection: $targetDate, in: Date.now..., displayedComponents: .date)
                    }
                    if let target, hasTargetDate {
                        let months = max(1, Calendar.current.dateComponents([.month], from: .now, to: targetDate).month ?? 1)
                        let needed = MoneyMath.round(max(0, target - starting - (goal?.contributionsTotal ?? 0)) / Decimal(months),
                                                     currencyCode: code, mode: .up)
                        Text("About \(needed.formattedCurrency(code)) a month.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Timeline")
                }

                Section {
                    Picker("Linked account", selection: $linkedAccount) {
                        Text("None").tag(FinancialAccount?.none)
                        ForEach(space.activeAccounts.filter { $0.accountType != .loanReceivable }) { account in
                            Label(account.name, systemImage: account.accountType.systemImage).tag(Optional(account))
                        }
                    }
                } header: {
                    Text("Where the money lives")
                } footer: {
                    Text("Optional. With a linked account (e.g. Savings), adding money can also record a transfer into it.")
                }

                Section("Icon") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 12) {
                        ForEach(Self.symbols, id: \.self) { symbol in
                            Button {
                                symbolName = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .frame(width: 32, height: 32)
                                    .foregroundStyle(symbolName == symbol ? Color.white : Color.primary)
                                    .background(symbolName == symbol ? Color(hex: colorHex) : Color.clear, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(symbol)
                        }
                    }
                    HStack {
                        ForEach(Self.colors, id: \.self) { hex in
                            Button {
                                colorHex = hex
                            } label: {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 28, height: 28)
                                    .overlay {
                                        if colorHex == hex {
                                            Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .navigationTitle(goal == nil ? "New Goal" : "Edit Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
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
        guard isValid, let target else { return }
        let target_ = goal ?? {
            let created = SavingsGoal(name: name, targetAmount: target)
            modelContext.insert(created)
            created.space = space
            return created
        }()
        target_.name = name.trimmingCharacters(in: .whitespaces)
        target_.targetAmount = target
        target_.savedAmount = starting
        target_.targetDate = hasTargetDate ? Calendar.current.startOfDay(for: targetDate) : nil
        target_.symbolName = symbolName
        target_.colorHex = colorHex
        target_.linkedAccount = linkedAccount
        do {
            try modelContext.save()
            try GoalsEngine.updateCompletion(of: target_, in: modelContext)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
