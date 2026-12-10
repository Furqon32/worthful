import SwiftData
import SwiftUI

/// Edit target allocation percentages per asset class (must add up to 100) and the drift band.
struct AllocationTargetsEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let space: Space
    @State private var targets: [AssetClass: Int]
    @State private var band: Int
    @State private var errorMessage: String?

    init(space: Space) {
        self.space = space
        var initial: [AssetClass: Int] = [:]
        for (assetClass, value) in space.allocationTargets {
            initial[assetClass] = NSDecimalNumber(decimal: MoneyMath.round(value, scale: 0)).intValue
        }
        _targets = State(initialValue: initial)
        _band = State(initialValue: NSDecimalNumber(decimal: MoneyMath.round(space.rebalanceBandPercent, scale: 0)).intValue)
    }

    private var total: Int { targets.values.reduce(0, +) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(AssetClass.allCases) { assetClass in
                        Stepper(value: binding(for: assetClass), in: 0...100, step: 5) {
                            HStack {
                                Label(assetClass.displayName, systemImage: assetClass.systemImage)
                                    .foregroundStyle(Color(hex: assetClass.colorHex))
                                Spacer()
                                Text("\(targets[assetClass] ?? 0)%")
                                    .monospacedDigit()
                                    .foregroundStyle((targets[assetClass] ?? 0) == 0 ? Color.secondary : Color.primary)
                            }
                        }
                    }
                } header: {
                    Text("Target mix")
                } footer: {
                    HStack {
                        Text("Total")
                        Spacer()
                        Text("\(total)%")
                            .monospacedDigit()
                            .fontWeight(.semibold)
                            .foregroundStyle(total == 100 ? Color.green : Color.orange)
                    }
                }

                Section {
                    Button("Use My Current Mix") { useCurrentMix() }
                        .disabled((space.holdings ?? []).isEmpty)
                    if total != 100 && total > 0 {
                        Button("Scale to 100%") { scaleTo100() }
                    }
                }

                Section {
                    Stepper(value: $band, in: 1...25) {
                        LabeledContent("Rebalance when off by", value: "\(band) pts")
                    }
                } header: {
                    Text("Tolerance")
                } footer: {
                    Text("Worthful flags your portfolio when any class drifts more than this many percentage points from its target. 5 is a common choice.")
                }
            }
            .navigationTitle("Allocation Targets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(total != 100)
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

    private func binding(for assetClass: AssetClass) -> Binding<Int> {
        Binding(
            get: { targets[assetClass] ?? 0 },
            set: { targets[assetClass] = $0 }
        )
    }

    private func useCurrentMix() {
        let mix = RebalancingEngine.currentMixTargets(
            RebalancingEngine.holdingValues(space.holdings ?? [], currencyCode: space.baseCurrencyCode)
        )
        targets = mix.mapValues { NSDecimalNumber(decimal: $0).intValue }
    }

    /// Scales whole-number targets to 100 using the largest-remainder method.
    private func scaleTo100() {
        let classes = AssetClass.allCases.filter { (targets[$0] ?? 0) > 0 }
        guard total > 0 else { return }
        let exact = Dictionary(uniqueKeysWithValues: classes.map { ($0, Decimal(targets[$0] ?? 0) * 100 / Decimal(total)) })
        let scaled = RebalancingEngine.largestRemainder(exact)
        targets = scaled
    }

    private func save() {
        var stored: [AssetClass: Decimal] = [:]
        for (assetClass, value) in targets where value > 0 { stored[assetClass] = Decimal(value) }
        space.allocationTargets = stored
        space.rebalanceBandPercent = Decimal(band)
        do {
            try modelContext.save()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
