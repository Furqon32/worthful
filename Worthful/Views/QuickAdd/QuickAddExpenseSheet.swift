import SwiftData
import SwiftUI

/// Fast entry for expenses, income and transfers: custom keypad, merchant-based category
/// suggestions, foreign currency with a live base-currency preview, and "Save & New".
struct QuickAddExpenseSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var draft: QuickAddDraft
    @State private var errorMessage: String?
    @State private var savedCount = 0
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case merchant
        case note
        case rate
    }

    init(space: Space, initialKind: TransactionKind = .expense) {
        let draft = QuickAddDraft(space: space)
        draft.setKind(initialKind)
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 20) {
                        kindPicker
                        amountHeader
                        if draft.isForeignCurrency {
                            exchangeRateCard
                        }
                        detailsCard
                        if draft.kind != .transfer {
                            categoryGrid
                        }
                    }
                    .padding()
                }
                .scrollDismissesKeyboard(.interactively)

                if focusedField == nil {
                    bottomBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: focusedField)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(draft.space.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(andClose: true) }
                        .disabled(!draft.canSave)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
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
            .sensoryFeedback(.success, trigger: savedCount)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    // MARK: Sections

    private var kindPicker: some View {
        Picker("Type", selection: Binding(get: { draft.kind }, set: { draft.setKind($0) })) {
            Text("Expense").tag(TransactionKind.expense)
            Text("Income").tag(TransactionKind.income)
            Text("Transfer").tag(TransactionKind.transfer)
        }
        .pickerStyle(.segmented)
    }

    private var amountHeader: some View {
        VStack(spacing: 6) {
            Menu {
                Picker("Currency", selection: Binding(get: { draft.currencyCode }, set: { draft.setCurrency($0) })) {
                    ForEach(draft.availableCurrencies, id: \.self) { code in
                        Text(code).tag(code)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(draft.currencyCode).font(.headline)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.thinMaterial, in: Capsule())
            }

            Text(draft.amount.displayText())
                .font(.system(size: 56, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .contentTransition(.numericText())
                .animation(.snappy, value: draft.amount)
                .foregroundStyle(draft.amount.isZero ? Color.secondary : Color.primary)
                .accessibilityLabel("Amount \(draft.amount.decimal.formattedCurrency(draft.currencyCode))")

            if draft.isForeignCurrency, let base = draft.baseAmountPreview {
                Text("≈ \(base.formattedCurrency(draft.space.baseCurrencyCode))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { focusedField = nil }
    }

    private var exchangeRateCard: some View {
        @Bindable var draft = self.draft
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("1 \(draft.currencyCode) =")
                TextField("Rate", text: $draft.rateText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .focused($focusedField, equals: .rate)
                Text(draft.space.baseCurrencyCode)
                    .foregroundStyle(.secondary)
            }
            Toggle("Remember this rate", isOn: $draft.rememberRate)
            if draft.exchangeRate == nil {
                Text("Enter a rate above zero.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var detailsCard: some View {
        @Bindable var draft = self.draft
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: draft.kind == .transfer ? "text.alignleft" : "storefront")
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
                TextField(draft.kind == .transfer ? "Description" : "Merchant", text: $draft.merchant)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .focused($focusedField, equals: .merchant)
                    .onChange(of: draft.merchant) { draft.merchantDidChange() }
            }
            .padding(.vertical, 12)

            Divider()

            LabeledContent {
                Picker(draft.kind == .transfer ? "From" : "Account", selection: $draft.account) {
                    ForEach(draft.accounts) { account in
                        Label(account.name, systemImage: account.accountType.systemImage).tag(Optional(account))
                    }
                }
                .labelsHidden()
            } label: {
                Label(draft.kind == .transfer ? "From" : "Account", systemImage: "creditcard")
            }
            .padding(.vertical, 6)

            if draft.kind == .transfer {
                Divider()
                LabeledContent {
                    Picker("To", selection: $draft.destination) {
                        Text("Choose…").tag(FinancialAccount?.none)
                        ForEach(draft.destinationAccounts) { account in
                            Label(account.name, systemImage: account.accountType.systemImage).tag(Optional(account))
                        }
                    }
                    .labelsHidden()
                } label: {
                    Label("To", systemImage: "arrow.right.circle")
                }
                .padding(.vertical, 6)
            }

            Divider()

            DatePicker(selection: $draft.date, displayedComponents: [.date, .hourAndMinute]) {
                Label("Date", systemImage: "calendar")
            }
            .padding(.vertical, 6)

            Divider()

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: "note.text")
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
                TextField("Note", text: $draft.note, axis: .vertical)
                    .lineLimit(1...3)
                    .focused($focusedField, equals: .note)
            }
            .padding(.vertical, 12)
        }
        .padding(.horizontal)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var categoryGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Category").font(.headline)
                Spacer()
                if draft.isShowingSuggestion {
                    Label("Suggested", systemImage: "sparkles")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if draft.categories.isEmpty {
                Text("No \(draft.kind == .income ? "income" : "expense") categories in this Space yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                    ForEach(draft.categories) { category in
                        CategoryChip(
                            name: category.name,
                            symbolName: category.symbolName,
                            tint: Color(hex: category.colorHex),
                            isSelected: draft.category?.persistentModelID == category.persistentModelID
                        ) {
                            draft.select(category)
                        }
                    }
                }
            }
        }
    }

    private var bottomBar: some View {
        @Bindable var draft = self.draft
        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    save(andClose: false)
                } label: {
                    Text("Save & New").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    save(andClose: true)
                } label: {
                    Text(draft.saveTitle).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .disabled(!draft.canSave)

            AmountKeypad(input: $draft.amount)
        }
        .padding(.horizontal)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.bar)
    }

    // MARK: Actions

    private func save(andClose: Bool) {
        do {
            try draft.save(in: modelContext)
            savedCount += 1
            if andClose {
                dismiss()
            } else {
                draft.resetForNextEntry()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
