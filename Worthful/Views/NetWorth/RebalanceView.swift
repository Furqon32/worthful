import Charts
import SwiftData
import SwiftUI

/// Shows how far each asset class is from target and what to buy (or sell) to fix it.
struct RebalanceView: View {
    let space: Space

    @State private var mode: RebalanceMode = .buyOnly
    @State private var cashText = ""
    @State private var isEditingTargets = false

    private var code: String { space.baseCurrencyCode }

    private var newCash: Decimal {
        AmountTextParser.positiveAmount(from: cashText, currencyCode: code) ?? 0
    }

    var body: some View {
        let plan = RebalancingEngine.plan(
            holdings: RebalancingEngine.holdingValues(space.holdings ?? [], currencyCode: code),
            targets: space.allocationTargets,
            newCash: newCash,
            mode: mode,
            band: space.rebalanceBandPercent,
            currencyCode: code
        )

        List {
            if !plan.hasTargets {
                Section {
                    ContentUnavailableView {
                        Label("No Targets Yet", systemImage: "scalemass")
                    } description: {
                        Text("Choose what share of your investments should go to each asset class.")
                    } actions: {
                        Button("Set Targets") { isEditingTargets = true }.buttonStyle(.borderedProminent)
                    }
                }
            } else {
                statusSection(plan)
                driftSection(plan)
                inputSection(plan)
                tradesSection(plan)
            }
        }
        .navigationTitle("Rebalance")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Targets", systemImage: "slider.horizontal.3") { isEditingTargets = true }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
        .sheet(isPresented: $isEditingTargets) {
            AllocationTargetsEditor(space: space)
        }
    }

    // MARK: Sections

    private func statusSection(_ plan: RebalancePlan) -> some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: plan.needsRebalancing ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .font(.title2)
                    .foregroundStyle(plan.needsRebalancing ? Color.orange : Color.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.needsRebalancing ? "Time to rebalance" : "Within your tolerance")
                        .font(.headline)
                    Text("Largest drift \(plan.maxDrift.formatted(.number.precision(.fractionLength(1)))) pts · tolerance \(plan.band.formatted()) pts")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            if !plan.targetsAddUp {
                Label("Your targets add up to \(plan.targetsTotal.formatted())%, so they're scaled to 100%.", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func driftSection(_ plan: RebalancePlan) -> some View {
        Section("Current vs Target") {
            Chart {
                ForEach(plan.rows) { row in
                    BarMark(x: .value("Class", row.assetClass.displayName), y: .value("Share", row.currentPercent.uiFraction))
                        .foregroundStyle(by: .value("Series", "Now"))
                        .position(by: .value("Series", "Now"))
                    BarMark(x: .value("Class", row.assetClass.displayName), y: .value("Share", row.targetPercent.uiFraction))
                        .foregroundStyle(by: .value("Series", "Target"))
                        .position(by: .value("Series", "Target"))
                    if plan.hasTrades {
                        BarMark(x: .value("Class", row.assetClass.displayName), y: .value("Share", row.afterPercent.uiFraction))
                            .foregroundStyle(by: .value("Series", "After"))
                            .position(by: .value("Series", "After"))
                    }
                }
            }
            .chartForegroundStyleScale(["Now": Color.blue, "Target": Color.secondary.opacity(0.5), "After": Color.green])
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel { if let v = value.as(Double.self) { Text("\(Int(v))%") } }
                }
            }
            .frame(height: 200)
            .padding(.vertical, 6)

            ForEach(plan.rows) { row in
                HStack {
                    Circle().fill(Color(hex: row.assetClass.colorHex)).frame(width: 8, height: 8)
                    Text(row.assetClass.displayName)
                    Spacer()
                    Text("\(row.currentPercent.formatted(.number.precision(.fractionLength(1))))% → \(row.targetPercent.formatted(.number.precision(.fractionLength(0))))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Text((row.drift > 0 ? "+" : "") + row.drift.formatted(.number.precision(.fractionLength(1))))
                        .monospacedDigit()
                        .frame(minWidth: 48, alignment: .trailing)
                        .foregroundStyle(row.isOutsideBand(plan.band) ? Color.orange : Color.secondary)
                }
                .font(.subheadline)
            }
        }
    }

    private func inputSection(_ plan: RebalancePlan) -> some View {
        Section {
            Picker("Method", selection: $mode) {
                ForEach(RebalanceMode.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            LabeledContent("New money to invest") {
                TextField(code, text: $cashText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
            }
        } footer: {
            Text(mode == .buyOnly
                 ? "Puts new money into the classes that are furthest below target. Nothing is sold, so there are no taxes or fees from selling."
                 : "Buys and sells so every class lands exactly on target, including any new money.")
        }
    }

    @ViewBuilder
    private func tradesSection(_ plan: RebalancePlan) -> some View {
        Section {
            if !plan.hasTrades {
                Text(mode == .buyOnly ? "Enter an amount above to see where it should go." : "You're exactly on target. Nothing to do.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(plan.rows.filter { $0.trade != 0 }) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(row.assetClass.displayName, systemImage: row.assetClass.systemImage)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text((row.trade > 0 ? "Buy " : "Sell ") + abs(row.trade).formattedCurrency(code))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(row.trade > 0 ? Color.green : Color.red)
                        }
                        if row.holdingTrades.isEmpty {
                            Text("You don't hold anything in \(row.assetClass.displayName) yet. Add a holding to see a suggestion.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(row.holdingTrades) { trade in
                                HStack {
                                    Text(trade.name).lineLimit(1)
                                    Spacer()
                                    if let units = trade.units {
                                        Text("≈ \(abs(units).formatted()) units")
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(abs(trade.amount).formattedCurrency(code)).monospacedDigit()
                                }
                                .font(.caption)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("Suggested Trades")
        } footer: {
            if plan.hasTrades {
                Text("Buys \(plan.totalBuys.formattedCurrency(code)) · Sells \(abs(plan.totalSells).formattedCurrency(code)). This is arithmetic on your own targets, not investment advice. Log trades by updating each holding's quantity.")
            }
        }
    }
}
