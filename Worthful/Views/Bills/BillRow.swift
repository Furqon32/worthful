import SwiftUI

struct BillRow: View {
    let rule: RecurringRule
    let dueDate: Date?
    let asOf: Date
    var onPay: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(rule.displayName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    if rule.autoPost {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Logs automatically")
                    }
                    if !rule.remindersEnabled {
                        Image(systemName: "bell.slash")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("No reminder")
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(amountText)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(rule.kind == .income ? Color.green : Color.primary)
                Text(dueText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(dueColor)
            }

            if let onPay {
                Button(rule.kind == .income ? "Got it" : "Pay", action: onPay)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var daysUntilDue: Int? {
        dueDate.map { Calendar.current.days(from: asOf, to: $0) }
    }

    private var dueText: String {
        guard let dueDate, let days = daysUntilDue else { return rule.isActive ? "Ended" : "Paused" }
        switch days {
        case ..<0: return "Overdue \(-days)d"
        case 0: return "Today"
        case 1: return "Tomorrow"
        case 2...6: return dueDate.formatted(.dateTime.weekday(.wide))
        default: return dueDate.formatted(.dateTime.day().month(.abbreviated))
        }
    }

    private var dueColor: Color {
        guard let days = daysUntilDue else { return .secondary }
        if days < 0 { return .red }
        if days <= 1 { return .orange }
        return .secondary
    }

    private var amountText: String {
        let formatted = rule.amount.formattedCurrency(rule.currencyCode)
        switch rule.kind {
        case .income: return "+" + formatted
        case .expense: return formatted
        case .transfer: return formatted
        }
    }

    private var subtitle: String {
        var parts = [rule.frequency.summary(interval: rule.interval)]
        if rule.kind == .transfer {
            parts.append("\(rule.account?.name ?? "?") → \(rule.transferToAccount?.name ?? "?")")
        } else if let account = rule.account {
            parts.append(account.name)
        }
        return parts.joined(separator: " · ")
    }

    private var symbol: String {
        switch rule.kind {
        case .transfer: "arrow.left.arrow.right"
        case .income: rule.category?.symbolName ?? "arrow.down.circle"
        case .expense: rule.category?.symbolName ?? "calendar"
        }
    }

    private var tint: Color {
        if rule.kind == .transfer { return .blue }
        guard let category = rule.category else { return .indigo }
        return Color(hex: category.colorHex)
    }
}
