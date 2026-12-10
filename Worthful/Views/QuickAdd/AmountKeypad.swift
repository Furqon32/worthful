import SwiftUI

/// Calculator-style keypad bound to an `AmountInput`. Long-press ⌫ clears.
struct AmountKeypad: View {
    @Binding var input: AmountInput

    private enum Key: Hashable {
        case digit(Int)
        case decimal
        case delete
    }

    private static let rows: [[Key]] = [
        [.digit(1), .digit(2), .digit(3)],
        [.digit(4), .digit(5), .digit(6)],
        [.digit(7), .digit(8), .digit(9)],
        [.decimal, .digit(0), .delete]
    ]

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Self.rows.indices, id: \.self) { rowIndex in
                GridRow {
                    ForEach(Self.rows[rowIndex], id: \.self) { key in
                        keyButton(key)
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: input)
    }

    private func keyButton(_ key: Key) -> some View {
        Button {
            press(key)
        } label: {
            label(for: key)
                .font(.title2.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(key == .decimal && (input.fractionDigits == 0 || input.hasDecimalSeparator))
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                if key == .delete { input.clear() }
            }
        )
        .accessibilityLabel(accessibilityLabel(for: key))
    }

    @ViewBuilder
    private func label(for key: Key) -> some View {
        switch key {
        case .digit(let digit):
            Text("\(digit)")
        case .decimal:
            Text(Locale.current.decimalSeparator ?? ".")
        case .delete:
            Image(systemName: "delete.left")
        }
    }

    private func accessibilityLabel(for key: Key) -> String {
        switch key {
        case .digit(let digit): "\(digit)"
        case .decimal: "Decimal point"
        case .delete: "Delete"
        }
    }

    private func press(_ key: Key) {
        switch key {
        case .digit(let digit): input.append(digit: digit)
        case .decimal: input.appendDecimalSeparator()
        case .delete: input.deleteLast()
        }
    }
}
