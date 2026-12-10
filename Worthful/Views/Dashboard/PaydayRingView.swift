import SwiftUI

extension PaceStatus {
    var color: Color {
        switch self {
        case .onTrack: .green
        case .caution: .orange
        case .over: .red
        }
    }
}

/// Outer ring: share of the cycle budget spent (colored by pace).
/// Inner ring: share of the payday cycle elapsed.
/// Centre: what's safe to spend today.
struct PaydayRingView: View {
    let snapshot: SpaceBudgetSnapshot

    @State private var animatedSpent: Double = 0
    @State private var animatedElapsed: Double = 0

    private var spentTarget: Double { min(1, max(0, snapshot.pace.spentFraction.uiFraction)) }
    private var elapsedTarget: Double { min(1, max(0, snapshot.pace.elapsedFraction.uiFraction)) }
    private var tint: Color { snapshot.pace.status.color }

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                ring(progress: animatedSpent, lineWidth: 22, color: tint)
                ring(progress: animatedElapsed, lineWidth: 8, color: .secondary)
                    .padding(30)
                centre
                    .padding(48)
            }
            .frame(width: 250, height: 250)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary)

            HStack(spacing: 20) {
                legend(color: tint, title: "Budget used", value: snapshot.pace.spentFraction)
                legend(color: .secondary, title: "Cycle elapsed", value: snapshot.pace.elapsedFraction)
            }
            .font(.footnote)

            Label(snapshot.pace.status.label, systemImage: statusSymbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(tint.opacity(0.12), in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            withAnimation(.spring(duration: 0.9, bounce: 0.15)) {
                animatedSpent = spentTarget
                animatedElapsed = elapsedTarget
            }
        }
        .onChange(of: spentTarget) { _, newValue in
            withAnimation(.smooth) { animatedSpent = newValue }
        }
        .onChange(of: elapsedTarget) { _, newValue in
            withAnimation(.smooth) { animatedElapsed = newValue }
        }
    }

    private var centre: some View {
        let code = snapshot.currencyCode
        let today = snapshot.safeToSpend.remainingToday
        return VStack(spacing: 4) {
            Text(today < 0 ? "Over today" : "Safe today")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Text(today.formattedCurrency(code))
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(today < 0 ? Color.red : Color.primary)
                .contentTransition(.numericText())
            Text(daysText)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
    }

    private var daysText: String {
        switch snapshot.daysRemaining {
        case 0: "Payday is here"
        case 1: "Last day before payday"
        default: "\(snapshot.daysRemaining) days to payday"
        }
    }

    private var statusSymbol: String {
        switch snapshot.pace.status {
        case .onTrack: "checkmark.circle.fill"
        case .caution: "gauge.with.dots.needle.67percent"
        case .over: "exclamationmark.triangle.fill"
        }
    }

    private var accessibilitySummary: String {
        let code = snapshot.currencyCode
        return "Safe to spend today \(snapshot.safeToSpend.remainingToday.formattedCurrency(code)). "
            + "\(snapshot.pace.spentFraction.formatted(.percent.precision(.fractionLength(0)))) of budget used, "
            + "\(snapshot.pace.elapsedFraction.formatted(.percent.precision(.fractionLength(0)))) of cycle elapsed. "
            + "\(daysText). \(snapshot.pace.status.label)."
    }

    private func ring(progress: Double, lineWidth: CGFloat, color: Color) -> some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.15), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }

    private func legend(color: Color, title: String, value: Decimal) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).foregroundStyle(.secondary)
            Text(value.formatted(.percent.precision(.fractionLength(0))))
                .fontWeight(.semibold)
                .monospacedDigit()
        }
    }
}
