import Charts
import SwiftData
import SwiftUI

struct NetWorthView: View {
    @Environment(\.modelContext) private var modelContext
    let space: Space

    @State private var range: NetWorthRange = .quarter
    @State private var selectedDate: Date?
    @State private var now = Date.now

    var body: some View {
        let code = space.baseCurrencyCode
        let breakdown = NetWorthEngine.breakdown(for: space, asOf: now)
        let points = NetWorthEngine.series(for: space, range: range, now: now)
        let change = NetWorthEngine.change(in: points, currencyCode: code)
        let selected = selectedDate.flatMap { date in points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }

        List {
            Section {
                header(breakdown: breakdown, change: change, selected: selected, code: code)
                    .listRowSeparator(.hidden)
                chart(points: points, selected: selected, code: code)
                    .frame(height: 200)
                    .listRowSeparator(.hidden)
                Picker("Range", selection: $range) {
                    ForEach(NetWorthRange.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if points.count < 3 {
                    Text("History builds up as you use the app: Worthful saves one point a day.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                compositionBar(breakdown: breakdown)
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            }

            groupSection("Assets", total: breakdown.assets, groups: breakdown.assetGroups, code: code, tint: .green)

            Section {
                NavigationLink {
                    HoldingsListView(space: space)
                } label: {
                    HStack {
                        Label("Investments", systemImage: "chart.pie.fill")
                            .font(.headline)
                        Spacer()
                        Text(breakdown.investments.formattedCurrency(code))
                            .font(.headline)
                            .monospacedDigit()
                    }
                }
                ForEach(breakdown.investmentGroups) { group in
                    HStack {
                        Label(group.title, systemImage: group.systemImage)
                        Spacer()
                        Text(group.total.formattedCurrency(code)).monospacedDigit()
                    }
                    .font(.subheadline)
                }
            }

            groupSection("Liabilities", total: breakdown.liabilities, groups: breakdown.liabilityGroups, code: code, tint: .red)
        }
        .navigationTitle("Net Worth")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                NavigationLink {
                    RebalanceView(space: space)
                } label: {
                    Label("Rebalance", systemImage: "scalemass")
                }
            }
        }
        .onAppear {
            NetWorthEngine.recordSnapshot(for: space, in: modelContext)
            try? modelContext.save()
            now = .now
        }
    }

    // MARK: Header & chart

    private func header(breakdown: NetWorthBreakdown, change: NetWorthChange?, selected: NetWorthPoint?, code: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(selected.map { $0.date.formatted(date: .abbreviated, time: .omitted) } ?? "Today")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text((selected?.netWorth ?? breakdown.netWorth).formattedCurrency(code))
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            if selected == nil, let change {
                HStack(spacing: 4) {
                    Image(systemName: change.amount >= 0 ? "arrow.up.right" : "arrow.down.right")
                    Text((change.amount >= 0 ? "+" : "") + change.amount.formattedCurrency(code))
                    if let fraction = change.fraction {
                        Text("(\(fraction.formatted(.percent.precision(.fractionLength(1)))))")
                    }
                    Text("since \(change.since.formatted(.dateTime.day().month(.abbreviated)))")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(change.amount >= 0 ? Color.green : Color.red)
            }
        }
        .padding(.top, 4)
    }

    private func chart(points: [NetWorthPoint], selected: NetWorthPoint?, code: String) -> some View {
        let values = points.map(\.netWorth)
        let low = values.min() ?? 0
        let high = values.max() ?? 0
        let padding = max((high - low) / 10, 1)
        let rising = (points.last?.netWorth ?? 0) >= (points.first?.netWorth ?? 0)
        let tint: Color = rising ? .green : .red

        return Chart {
            ForEach(points) { point in
                AreaMark(
                    x: .value("Date", point.date),
                    yStart: .value("Base", (low - padding).uiFraction),
                    yEnd: .value("Net worth", point.netWorth.uiFraction)
                )
                .foregroundStyle(LinearGradient(colors: [tint.opacity(0.25), tint.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)

                LineMark(x: .value("Date", point.date), y: .value("Net worth", point.netWorth.uiFraction))
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            if let selected {
                RuleMark(x: .value("Selected", selected.date))
                    .foregroundStyle(.secondary.opacity(0.5))
                PointMark(x: .value("Date", selected.date), y: .value("Net worth", selected.netWorth.uiFraction))
                    .foregroundStyle(tint)
                    .symbolSize(80)
            }
        }
        .chartYScale(domain: (low - padding).uiFraction...(high + padding).uiFraction)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(number, format: .number.notation(.compactName))
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            }
        }
        .chartXSelection(value: $selectedDate)
        .accessibilityLabel("Net worth over time")
    }

    // MARK: Composition

    private func compositionBar(breakdown: NetWorthBreakdown) -> some View {
        let parts: [(String, Decimal, Color)] = [
            ("Cash & accounts", breakdown.assets, .green),
            ("Investments", breakdown.investments, .blue),
            ("Debt", abs(breakdown.liabilities), .red)
        ]
        let gross = MoneyMath.sum(parts.map(\.1))
        return VStack(alignment: .leading, spacing: 10) {
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(parts.filter { $0.1 > 0 }, id: \.0) { part in
                        Capsule()
                            .fill(part.2)
                            .frame(width: max(4, proxy.size.width * (gross > 0 ? (part.1 / gross).uiFraction : 0) - 2))
                    }
                }
            }
            .frame(height: 10)
            HStack {
                ForEach(parts, id: \.0) { part in
                    HStack(spacing: 4) {
                        Circle().fill(part.2).frame(width: 7, height: 7)
                        Text(part.0).font(.caption)
                        Text(gross > 0 ? (part.1 / gross).formatted(.percent.precision(.fractionLength(0))) : "0%")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder
    private func groupSection(_ title: String, total: Decimal, groups: [NetWorthGroup], code: String, tint: Color) -> some View {
        if !groups.isEmpty {
            Section {
                ForEach(groups) { group in
                    DisclosureGroup {
                        ForEach(group.lines) { line in
                            HStack {
                                Text(line.name).font(.subheadline)
                                Spacer()
                                Text(line.amount.formattedCurrency(code)).font(.subheadline).monospacedDigit()
                            }
                        }
                    } label: {
                        HStack {
                            Label(group.title, systemImage: group.systemImage)
                            Spacer()
                            Text(group.total.formattedCurrency(code)).monospacedDigit()
                        }
                    }
                }
            } header: {
                HStack {
                    Text(title)
                    Spacer()
                    Text(total.formattedCurrency(code))
                        .foregroundStyle(tint)
                        .monospacedDigit()
                }
            }
        }
    }
}
