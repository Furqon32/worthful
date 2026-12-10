import SwiftData
import SwiftUI

/// Add or edit an investment. Prices are in the Space's base currency.
struct HoldingEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let space: Space
    let holding: AssetHolding?

    @State private var name: String
    @State private var ticker: String
    @State private var assetClass: AssetClass
    @State private var quantityText: String
    @State private var costText: String
    @State private var priceText: String
    @State private var notes: String
    @State private var errorMessage: String?

    init(space: Space, holding: AssetHolding?) {
        self.space = space
        self.holding = holding
        _name = State(initialValue: holding?.name ?? "")
        _ticker = State(initialValue: holding?.ticker ?? "")
        _assetClass = State(initialValue: holding?.assetClass ?? .stocks)
        _quantityText = State(initialValue: holding.map { $0.quantity.description } ?? "")
        _costText = State(initialValue: holding.map { $0.averageUnitCost.description } ?? "")
        _priceText = State(initialValue: holding.map { $0.currentUnitPrice.description } ?? "")
        _notes = State(initialValue: holding?.notes ?? "")
    }

    private var code: String { space.baseCurrencyCode }

    /// Quantities can have many decimals (0.045 BTC), so they are parsed without currency rounding.
    private var quantity: Decimal? {
        guard let parsed = AmountTextParser.parse(quantityText), parsed.value > 0 else { return nil }
        return parsed.value
    }

    /// Unit prices keep up to 6 decimals (e.g. small-cap crypto).
    private func unitAmount(_ text: String) -> Decimal? {
        guard let parsed = AmountTextParser.parse(text), parsed.value >= 0 else { return nil }
        return MoneyMath.round(parsed.value, scale: 6)
    }

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && quantity != nil
            && unitAmount(costText) != nil && unitAmount(priceText) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (e.g. S&P 500 ETF)", text: $name)
                        .textInputAutocapitalization(.words)
                    TextField("Ticker (optional)", text: $ticker)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    Picker("Type", selection: $assetClass) {
                        ForEach(AssetClass.allCases) { Label($0.displayName, systemImage: $0.systemImage).tag($0) }
                    }
                }

                Section {
                    LabeledContent("Quantity") {
                        TextField("0", text: $quantityText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Average cost / unit") {
                        TextField(code, text: $costText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Current price / unit") {
                        TextField(code, text: $priceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("Position")
                } footer: {
                    if let holding {
                        Text("Price last updated \(holding.priceUpdatedAt.formatted(.relative(presentation: .named))).")
                    } else {
                        Text("Enter prices in \(code). For property, use quantity 1 and its estimated value.")
                    }
                }

                if let quantity, let cost = unitAmount(costText), let price = unitAmount(priceText) {
                    let value = MoneyMath.round(quantity * price, currencyCode: code)
                    let basis = MoneyMath.round(quantity * cost, currencyCode: code)
                    Section("Preview") {
                        LabeledContent("Market value", value: value.formattedCurrency(code))
                        LabeledContent("Cost basis", value: basis.formattedCurrency(code))
                        LabeledContent("Gain / loss") {
                            Text((value - basis >= 0 ? "+" : "") + (value - basis).formattedCurrency(code))
                                .foregroundStyle(value - basis >= 0 ? Color.green : Color.red)
                        }
                    }
                }

                Section("Notes") {
                    TextField("Optional", text: $notes, axis: .vertical).lineLimit(1...4)
                }
            }
            .navigationTitle(holding == nil ? "New Holding" : "Edit Holding")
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
        guard isValid, let quantity, let cost = unitAmount(costText), let price = unitAmount(priceText) else { return }
        let target: AssetHolding
        if let holding {
            target = holding
        } else {
            target = AssetHolding(name: name, assetClass: assetClass, quantity: quantity,
                                  averageUnitCost: cost, currentUnitPrice: price)
            modelContext.insert(target)
            target.space = space
        }
        if target.currentUnitPrice != price || holding == nil {
            target.priceUpdatedAt = .now
        }
        target.name = name.trimmingCharacters(in: .whitespaces)
        target.ticker = ticker.trimmingCharacters(in: .whitespaces).uppercased()
        target.assetClass = assetClass
        target.quantity = quantity
        target.averageUnitCost = cost
        target.currentUnitPrice = price
        target.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            NetWorthEngine.recordSnapshot(for: space, in: modelContext)
            try modelContext.save()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
