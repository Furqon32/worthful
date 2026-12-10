import Foundation

/// Decimal-only money helpers. Nothing in Worthful does monetary math with `Double`/`Float`.
enum MoneyMath {
    /// ISO 4217 currencies that have no minor unit.
    private static let zeroDecimalCurrencies: Set<String> = [
        "BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW",
        "PYG", "RWF", "UGX", "UYI", "VND", "VUV", "XAF", "XOF", "XPF"
    ]

    /// ISO 4217 currencies with three minor-unit digits.
    private static let threeDecimalCurrencies: Set<String> = [
        "BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND"
    ]

    static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// Number of fraction digits used by a currency (deterministic, not locale dependent).
    static func minorUnitDigits(for currencyCode: String) -> Int {
        let code = currencyCode.uppercased()
        if zeroDecimalCurrencies.contains(code) { return 0 }
        if threeDecimalCurrencies.contains(code) { return 3 }
        return 2
    }

    /// Rounds to the currency's minor units. Defaults to half-up (`.plain`), which matches card networks.
    static func round(
        _ value: Decimal,
        currencyCode: String,
        mode: NSDecimalNumber.RoundingMode = .plain
    ) -> Decimal {
        round(value, scale: minorUnitDigits(for: currencyCode), mode: mode)
    }

    static func round(_ value: Decimal, scale: Int, mode: NSDecimalNumber.RoundingMode = .plain) -> Decimal {
        var input = value
        var result = Decimal()
        NSDecimalRound(&result, &input, scale, mode)
        return result
    }

    /// Converts an original-currency amount into the base currency using `rate`
    /// (1 unit of original currency = `rate` units of base currency), rounded to base minor units.
    static func convertToBase(_ amount: Decimal, rate: Decimal, baseCurrencyCode: String) -> Decimal {
        round(amount * rate, currencyCode: baseCurrencyCode)
    }

    /// `part / whole`, rounded to `scale` digits. Returns 0 when `whole` is 0.
    static func fraction(_ part: Decimal, of whole: Decimal, scale: Int = 4) -> Decimal {
        guard whole != 0 else { return 0 }
        return round(part / whole, scale: scale)
    }

    /// Exact, locale-independent parse of a plain decimal string such as "1234.56".
    static func decimal(_ string: String) -> Decimal? {
        Decimal(string: string.trimmingCharacters(in: .whitespaces), locale: posixLocale)
    }

    static func sum<S: Sequence>(_ values: S) -> Decimal where S.Element == Decimal {
        values.reduce(Decimal.zero, +)
    }
}

extension Decimal {
    /// Exact decimal from a string literal. Use instead of float literals (`49.99` goes through `Double`).
    static func money(_ literal: String) -> Decimal {
        MoneyMath.decimal(literal) ?? .zero
    }

    func formattedCurrency(_ currencyCode: String) -> String {
        formatted(.currency(code: currencyCode))
    }

    /// For SwiftUI `ProgressView`/Charts geometry only. Never use the result for money math.
    var uiFraction: Double {
        NSDecimalNumber(decimal: self).doubleValue
    }
}
