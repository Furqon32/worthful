import AppIntents
import Foundation
import SwiftData

/// Wire this to a Shortcuts **Personal Automation → Transaction** trigger:
///   Amount  → Shortcut Input › Amount
///   Merchant → Shortcut Input › Merchant
///   Card Name or Last 4 → Shortcut Input › Card or Pass
/// Turn off "Ask Before Running" and "Notify When Run" for zero-tap logging.
struct LogApplePayTransactionIntent: AppIntent {
    // Computed rather than stored so Swift 6 doesn't require these types to be Sendable.
    static var title: LocalizedStringResource { "Log Apple Pay Transaction" }
    static var description: IntentDescription {
        IntentDescription(
            "Records an Apple Pay purchase in Worthful and matches it to the right card. Runs in the background.",
            categoryName: "Transactions"
        )
    }
    static var openAppWhenRun: Bool { false }
    static var isDiscoverable: Bool { true }

    /// Text, not a number: Shortcuts passes the Wallet amount as "SAR 42.50" / "$12.99",
    /// and text keeps full decimal precision.
    @Parameter(title: "Amount", description: "e.g. “SAR 42.50”, “$12.99”, “12,50 €”.")
    var amount: String

    @Parameter(title: "Currency Code", description: "ISO 4217 code. Optional if the amount already includes a currency.")
    var currencyCode: String?

    @Parameter(title: "Merchant")
    var merchant: String?

    @Parameter(title: "Card Name or Last 4", description: "The Card or Pass from the Apple Pay trigger, or the card's last 4 digits.")
    var cardNameOrLast4: String?

    @Parameter(title: "Date", description: "Defaults to now.")
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amount) at \(\.$merchant) using \(\.$cardNameOrLast4)") {
            \.$currencyCode
            \.$date
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let service = ApplePayLoggingService(context: WorthfulModelContainer.shared.mainContext)
        let outcome = try service.log(ApplePayTransactionInput(
            amountText: amount,
            currencyCode: currencyCode,
            merchant: merchant ?? "",
            cardNameOrLast4: cardNameOrLast4 ?? "",
            date: date ?? .now
        ))
        return .result(value: outcome.summary)
    }
}

struct WorthfulShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogApplePayTransactionIntent(),
            phrases: ["Log an Apple Pay purchase in \(.applicationName)"],
            shortTitle: "Log Apple Pay",
            systemImageName: "creditcard"
        )
    }
}
