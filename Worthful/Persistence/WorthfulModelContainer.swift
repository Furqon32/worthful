import Foundation
import SwiftData

/// One container shared by the app UI and App Intents (intents run in the app's process).
enum WorthfulModelContainer {
    /// Computed (not stored): `Schema` isn't `Sendable`, so a shared static instance isn't allowed in Swift 6.
    static var schema: Schema {
        Schema([
            Space.self,
            FinancialAccount.self,
            Transaction.self,
            BudgetCategory.self,
            AssetHolding.self,
            SavingsGoal.self,
            RecurringRule.self,
            GoalContribution.self,
            NetWorthSnapshot.self
        ])
    }

    static let shared: ModelContainer = makeContainer()

    /// Uses the private iCloud database from the app's entitlements (`.automatic`).
    /// Falls back to a local-only store if CloudKit isn't available (e.g. a free
    /// personal team without the iCloud capability), so the app always launches.
    static func makeContainer(inMemory: Bool = false) -> ModelContainer {
        let cloudConfiguration = ModelConfiguration(
            "Worthful",
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: inMemory ? .none : .automatic
        )
        do {
            return try ModelContainer(for: schema, configurations: [cloudConfiguration])
        } catch {
            let localConfiguration = ModelConfiguration(
                "Worthful-Local",
                schema: schema,
                isStoredInMemoryOnly: inMemory,
                cloudKitDatabase: .none
            )
            do {
                return try ModelContainer(for: schema, configurations: [localConfiguration])
            } catch {
                fatalError("Worthful could not open its data store: \(error)")
            }
        }
    }
}
