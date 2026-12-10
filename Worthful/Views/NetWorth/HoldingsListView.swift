import Charts
import SwiftData
import SwiftUI

struct HoldingsListView: View {
    @Environment(\.modelContext) private var modelContext
    let space: Space

    @State private var editing: HoldingEditorTarget?
    @State private var errorMessage: String?

    var body: some View {
        let code = space.baseCurrencyCode
        let holdings = space.holdings ?? []
        let byClass = Dictionary(grouping: holdings, by: \.assetClass)
        let total = space.totalHoldingsValue
        let cost = MoneyMath.sum(holdings.map { $0.costBasis(currencyCode: code) })
        let gain = total - cost
        let plan = RebalancingEngine.plan(
            holdings: RebalancingEngine.holdingValues(holdings, currencyCode: code),
            targets: space.allocationTargets,
            mode: .buyOnly,
            band: space.rebalanceBandPercent,
            currencyCode: code
        )

        List {
            if !holdings.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(total.formattedCurrency(code))
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        HStack(spacing: 4) {
                            Text((gain >= 0 ? "+" : "") + gain.formattedCurrency(code))
                            if cost > 0 {
                                Text("(\(MoneyMath.fraction(gain, of: cost).formatted(.percent.precision(.fractionLength(1)))))")
                            }
                            Text("unrealized").foregroundStyle(.secondary)
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(gain >= 0 ? Color.green : Color.red)
                    }
                    .padding(.vertical, 4)

                    allocationChart(plan: plan)
                        .frame(height: 160)

                    NavigationLink {
                        RebalanceView(space: space)
                    } label: {
                        HStack {
                            Label("Rebalance", systemImage: "scalemass")
                            Spacer()
                            if !plan.hasTargets {
                                Text("Set targets").foregroundStyle(.secondary)
                            } else if plan.needsRebalancing {
                                Text("Off by \(plan.maxDrift.formatted(.number.precision(.fractionLength(1)))) pts")
                                    .foregroundStyle(.orange)
                            } else {
                                Text("On target").foregroundStyle(.green)
                            }
                        }
                    }
                }
            }

            ForEach(AssetClass.allCases) { assetClass in
                if let items = byClass[assetClass], !items.isEmpty {
                    Section(assetClass.displayName) {
                        ForEach(items.sorted { $0.marketValue(currencyCode: code) > $1.marketValue(currencyCode: code) }) { holding in
                            Button {
                                editing = .edit(holding)
                            } label: {
                                HoldingRow(holding: holding, currencyCode: code)
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("Delete", role: .destructive) { delete(holding) }
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if holdings.isEmpty {
                ContentUnavailableView {
                    Label("No Investments", systemImage: "chart.pie")
                } description: {
                    Text("Add stocks, funds, gold, crypto or property to include them in your net worth.")
                } actions: {
                    Button("Add Holding") { editing = .new }.buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Investments")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Holding", systemImage: "plus") { editing = .new }
            }
        }
        .sheet(item: $editing) { target in
            HoldingEditor(space: space, holding: target.holding)
        }
        .alert(
            "Couldn't Delete",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func allocationChart(plan: RebalancePlan) -> some View {
        Chart(plan.rows) { row in
            BarMark(x: .value("Share", row.currentPercent.uiFraction), y: .value("Class", row.assetClass.displayName))
                .foregroundStyle(Color(hex: row.assetClass.colorHex))
                .annotation(position: .trailing) {
                    Text("\(row.currentPercent.formatted(.number.precision(.fractionLength(0))))%")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            if plan.hasTargets {
                PointMark(x: .value("Target", row.targetPercent.uiFraction),
                          y: .value("Class", row.assetClass.displayName))
                    .symbol {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.primary)
                            .frame(width: 3, height: 20)
                    }
            }
        }
        .chartXScale(domain: 0...100)
        .chartXAxis {
            AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                AxisGridLine()
                AxisValueLabel { if let v = value.as(Int.self) { Text("\(v)%") } }
            }
        }
        .accessibilityLabel("Allocation by asset class; black marks show targets")
    }

    private func delete(_ holding: AssetHolding) {
        modelContext.delete(holding)
        do {
            try modelContext.save()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

enum HoldingEditorTarget: Identifiable {
    case new
    case edit(AssetHolding)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let holding): holding.uuid.uuidString
        }
    }

    var holding: AssetHolding? {
        if case .edit(let holding) = self { return holding }
        return nil
    }
}

struct HoldingRow: View {
    let holding: AssetHolding
    let currencyCode: String

    var body: some View {
        let value = holding.marketValue(currencyCode: currencyCode)
        let gain = holding.unrealizedGain(currencyCode: currencyCode)
        let cost = holding.costBasis(currencyCode: currencyCode)

        HStack(spacing: 12) {
            Image(systemName: holding.assetClass.systemImage)
                .foregroundStyle(Color(hex: holding.assetClass.colorHex))
                .frame(width: 34, height: 34)
                .background(Color(hex: holding.assetClass.colorHex).opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(holding.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("\(holding.quantity.formatted()) × \(holding.currentUnitPrice.formattedCurrency(currencyCode))"
                     + (holding.ticker.isEmpty ? "" : " · \(holding.ticker)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(value.formattedCurrency(currencyCode))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                Text((gain >= 0 ? "+" : "") + (cost > 0 ? MoneyMath.fraction(gain, of: cost).formatted(.percent.precision(.fractionLength(1)))
                                                        : gain.formattedCurrency(currencyCode)))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(gain >= 0 ? Color.green : Color.red)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
