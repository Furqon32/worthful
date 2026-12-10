import Foundation

struct ParsedAmount: Hashable, Sendable {
    /// Signed value (negative for refunds such as "-12.00" or "(12.00)").
    let value: Decimal
    /// ISO 4217 code if one could be detected from a code or symbol.
    let currencyCode: String?
}

/// Parses the amount text Shortcuts hands over from an Apple Pay transaction, e.g.
/// "SAR 1,234.50", "$12.99", "12,50 €", "١٢٫٥٠ ر.س", "-23.10 USD".
///
/// Separator rules: if both `.` and `,` appear, the last one is the decimal separator.
/// A lone `,` followed by exactly three digits is a thousands separator ("1,234");
/// otherwise it's decimal ("12,50"). A single `.` is always decimal (so "1.234" is valid KWD).
enum AmountTextParser {
    private static let isoCodes: Set<String> = Set(Locale.Currency.isoCurrencies.map(\.identifier))

    /// Checked in order, so multi-character symbols win over "$".
    private static let symbols: [(symbol: String, code: String)] = [
        ("ر.س", "SAR"), ("د.إ", "AED"), ("د.ك", "KWD"), ("ر.ق", "QAR"), ("د.ب", "BHD"), ("ر.ع", "OMR"),
        ("US$", "USD"), ("C$", "CAD"), ("A$", "AUD"), ("NZ$", "NZD"), ("HK$", "HKD"), ("S$", "SGD"),
        ("﷼", "SAR"), ("€", "EUR"), ("£", "GBP"), ("¥", "JPY"), ("₹", "INR"), ("₩", "KRW"),
        ("₺", "TRY"), ("₱", "PHP"), ("₦", "NGN"), ("₫", "VND"), ("Rp", "IDR"), ("RM", "MYR"),
        ("SR", "SAR"), ("$", "USD")
    ]

    static func parse(_ text: String) -> ParsedAmount? {
        var working = westernizeDigits(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !working.isEmpty else { return nil }

        let isNegative = working.contains("-") || working.contains("−")
            || (working.hasPrefix("(") && working.hasSuffix(")"))

        // 1. ISO code from any run of exactly three ASCII letters ("SAR12.50", "12.50 usd").
        var detectedCode: String?
        for run in asciiLetterRuns(in: working) where run.count == 3 {
            let candidate = run.uppercased()
            if isoCodes.contains(candidate) {
                detectedCode = candidate
                break
            }
        }

        // 2. Symbols (removed from the text so dots inside "ر.س" can't corrupt the number).
        for entry in symbols where working.contains(entry.symbol) {
            if detectedCode == nil { detectedCode = entry.code }
            working = working.replacingOccurrences(of: entry.symbol, with: " ")
        }

        // 3. Keep only digits and separators.
        let numeric = String(working.filter { $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") })
        guard numeric.contains(where: \.isNumber) else { return nil }

        guard let normalized = normalizeSeparators(numeric),
              let magnitude = MoneyMath.decimal(normalized) else { return nil }

        return ParsedAmount(value: isNegative ? -magnitude : magnitude, currencyCode: detectedCode)
    }

    /// A positive amount typed into a form field, rounded to the currency (nil if empty, zero or unreadable).
    static func positiveAmount(from text: String, currencyCode: String) -> Decimal? {
        guard let parsed = parse(text), parsed.value != 0 else { return nil }
        return MoneyMath.round(abs(parsed.value), currencyCode: currencyCode)
    }

    /// Converts Arabic-Indic and Extended Arabic-Indic digits and separators to ASCII.
    static func westernizeDigits(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0660...0x0669: output.unicodeScalars.append(Unicode.Scalar(scalar.value - 0x0660 + 0x30) ?? scalar)
            case 0x06F0...0x06F9: output.unicodeScalars.append(Unicode.Scalar(scalar.value - 0x06F0 + 0x30) ?? scalar)
            case 0x066B: output.append(".") // Arabic decimal separator
            case 0x066C: output.append(",") // Arabic thousands separator
            default: output.unicodeScalars.append(scalar)
            }
        }
        return output
    }

    private static func asciiLetterRuns(in text: String) -> [String] {
        var runs: [String] = []
        var current = ""
        for character in text {
            if character.isASCII && character.isLetter {
                current.append(character)
            } else if !current.isEmpty {
                runs.append(current)
                current = ""
            }
        }
        if !current.isEmpty { runs.append(current) }
        return runs
    }

    private static func normalizeSeparators(_ numeric: String) -> String? {
        let dotCount = numeric.filter { $0 == "." }.count
        let commaCount = numeric.filter { $0 == "," }.count

        switch (dotCount, commaCount) {
        case (0, 0):
            return numeric
        case (_, 0):
            return dotCount == 1 ? numeric : numeric.replacingOccurrences(of: ".", with: "")
        case (0, _):
            if commaCount > 1 { return numeric.replacingOccurrences(of: ",", with: "") }
            let digitsAfter = numeric.split(separator: ",", omittingEmptySubsequences: false).last?.count ?? 0
            return digitsAfter == 3
                ? numeric.replacingOccurrences(of: ",", with: "")
                : numeric.replacingOccurrences(of: ",", with: ".")
        default:
            guard let lastDot = numeric.lastIndex(of: "."),
                  let lastComma = numeric.lastIndex(of: ",") else { return nil }
            if lastDot > lastComma {
                return numeric.replacingOccurrences(of: ",", with: "")
            }
            return numeric
                .replacingOccurrences(of: ".", with: "")
                .replacingOccurrences(of: ",", with: ".")
        }
    }
}
