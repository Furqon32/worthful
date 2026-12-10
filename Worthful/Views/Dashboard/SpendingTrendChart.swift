import Charts
import SwiftUI

/// Cumulative spending this cycle vs. an even pace to the budget.
/// Chart geometry uses `Double` (display only); all money math happened in `SpendingPace`.
struct SpendingTrendChart: View {
    let pace: SpendingPace
    let currencyCode: String
    let cycleEnd: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Spent").font(.caption).foregroundStyle(.secondary)
                    Text(pace.spent.formattedCurrency(currencyCode))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Projected").font(.caption).foregroundStyle(.secondary)
                    Text(pace.projectedTotal.formattedCurrency(currencyCode))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(pace.projectedTotal > pace.available ? Color.red : Color.primary)
                }
            }

            Chart {
                ForEach(pace.ideal) { point in
                    LineMark(
                        x: .value("Day", point.day, unit: .day),
                        y: .value("Amount", point.cumulative.uiFraction),
                        series: .value("Series", "Even pace")
                    )
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                }

                ForEach(pace.actual) { point in
                    AreaMark(
                        x: .value("Day", point.day, unit: .day),
                        y: .value("Amount", point.cumulative.uiFraction)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [pace.status.color.opacity(0.35), pace.status.color.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.monotone)

                    LineMark(
                        x: .value("Day", point.day, unit: .day),
                        y: .value("Amount", point.cumulative.uiFraction),
                        series: .value("Series", "Spent")
                    )
                    .foregroundStyle(pace.status.color)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.monotone)
                }

                if let last = pace.actual.last {
                    PointMark(
                        x: .value("Day", last.day, unit: .day),
                        y: .value("Amount", last.cumulative.uiFraction)
                    )
                    .foregroundStyle(pace.status.color)
                    .symbolSize(60)
                }
            }
            .chartXScale(domain: (pace.ideal.first?.day ?? .now)...cycleEnd)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(amount, format: .number.notation(.compactName))
                        }
                    }
                }
            }
            .frame(height: 180)
            .accessibilityLabel("Spending trend")
            .accessibilityValue(
                "Spent \(pace.spent.formattedCurrency(currencyCode)) of \(pace.available.formattedCurrency(currencyCode)). "
                + "Even pace by today is \(pace.budgetAtPace.formattedCurrency(currencyCode))."
            )
        }
    }
}
