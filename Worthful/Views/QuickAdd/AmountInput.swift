import Foundation

/// Keypad-driven amount entry. Stores what the user typed as a plain "123.45" string,
/// so the value is exact and never passes through `Double`.
struct AmountInput: Hashable, Sendable {
    static let maxIntegerDigits = 10

    private(set) var text: String = ""
    /// Allowed fraction digits (from the currency: 0 for JPY, 2 for SAR, 3 for KWD).
    private(set) var fractionDigits: Int

    init(fractionDigits: Int = 2) {
        self.fractionDigits = max(0, fractionDigits)
    }

    var decimal: Decimal {
        var source = text.isEmpty ? "0" : text
        if source.hasSuffix(".") { source.removeLast() }
        return MoneyMath.decimal(source) ?? 0
    }

    var isZero: Bool { decimal == 0 }

    var hasDecimalSeparator: Bool { text.contains(".") }

    mutating func append(digit: Int) {
        guard (0...9).contains(digit) else { return }
        if let dot = text.firstIndex(of: ".") {
            let typedFraction = text.distance(from: text.index(after: dot), to: text.endIndex)
            guard typedFraction < fractionDigits else { return }
            text.append(String(digit))
        } else {
            if text == "0" {
                text = String(digit)
                return
            }
            guard text.count < Self.maxIntegerDigits else { return }
            text.append(String(digit))
        }
    }

    mutating func appendDecimalSeparator() {
        guard fractionDigits > 0, !hasDecimalSeparator else { return }
        text = text.isEmpty ? "0." : text + "."
    }

    mutating func deleteLast() {
        guard !text.isEmpty else { return }
        text.removeLast()
        if text == "0" { text = "" }
    }

    mutating func clear() {
        text = ""
    }

    /// Switch currency precision, trimming any fraction digits the new currency doesn't allow.
    mutating func setFractionDigits(_ digits: Int) {
        fractionDigits = max(0, digits)
        guard let dot = text.firstIndex(of: ".") else { return }
        if fractionDigits == 0 {
            text = String(text[..<dot])
            return
        }
        let fraction = text[text.index(after: dot)...]
        if fraction.count > fractionDigits {
            text = String(text[...dot]) + String(fraction.prefix(fractionDigits))
        }
    }

    /// Grouped integer part + locale decimal separator, keeping what the user typed ("1,234.5").
    func displayText(locale: Locale = .current) -> String {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let integerPart = parts.first.map(String.init) ?? ""
        let integerValue = Int(integerPart.isEmpty ? "0" : integerPart) ?? 0
        var result = integerValue.formatted(.number.locale(locale).grouping(.automatic))
        if parts.count > 1 {
            result += (locale.decimalSeparator ?? ".") + parts[1]
        }
        return result
    }
}
