# Worthful

Personal iPhone budget, expense and net-worth tracker. Swift 6 · SwiftUI · SwiftData + private iCloud · App Intents.

## Testing from Windows (GitHub Actions)

Windows can't run Xcode, so the tests run on a Mac in GitHub's cloud. `Package.swift` describes the code as a Swift
package, and `.github/workflows/tests.yml` builds it and runs every test on an iPhone simulator each time you push.

1. **Install Git** (one time), then close and reopen PowerShell:
   ```powershell
   winget install --id Git.Git -e
   ```
2. **Create an empty repository** on github.com → **New repository**. Any name (e.g. `worthful`), **Private** is fine.
   Don't add a README, .gitignore or license.
3. **Push the code** from this folder (replace the URL with your repository's). Git opens a browser window to sign in
   to GitHub the first time:
   ```powershell
   git init -b main
   git add .
   git commit -m "Worthful"
   git remote add origin https://github.com/<you>/worthful.git
   git push -u origin main
   ```
4. **Watch the run**: on GitHub, open the repository's **Actions** tab → **Tests**. It takes about 5–15 minutes.
   - ✅ green: everything compiled and all tests passed.
   - ❌ red: open the run; the **Summary** page has a box titled *Compile errors and test failures*. Copy it into the
     chat to get fixes, then push again (`git add .`, `git commit -m "Fix"`, `git push`).
   - The full log and test results are under **Artifacts → test-results** at the bottom of the run.

Private repositories get a limited number of free Mac minutes per month (Mac minutes count extra); public
repositories are free. Each run here uses roughly 5–15 Mac minutes.

This proves the code compiles and the logic is right. To see the screens you still need a Mac (or a rented cloud Mac)
running the simulator or your iPhone.

## Xcode setup

1. **New project** → iOS → App. Product name `Worthful`, Interface SwiftUI, Storage **None** (the container is built in code), Testing System **Swift Testing**.
2. **Build settings** → Swift Language Version **6**, iOS Deployment Target **18.0**, iPhone only (Supported Destinations: remove iPad/Mac/Vision).
3. Delete the template `ContentView.swift` and `WorthfulApp.swift`, then drag the `Worthful/` folders below into the app target and `WorthfulTests/` into the test target.
4. **Signing & Capabilities** (app target):
   - **iCloud** → check **CloudKit** → add a container, e.g. `iCloud.<your-bundle-id>`.
   - **Background Modes** → check **Remote notifications** (lets CloudKit push changes from your other devices) and **Background fetch** (daily auto-posting of recurring bills).
   - **Info** tab → add `Permitted background task scheduler identifiers` (`BGTaskSchedulerPermittedIdentifiers`) with one item: `com.worthful.app.refresh`.
   - Bill reminders use local notifications; iOS asks for permission the first time reminders are scheduled. No capability needed.
   - Push Notifications is added automatically by the CloudKit capability.
   - No App Groups needed yet (add one later only if you build a widget).
   - iCloud needs a **paid** Apple Developer account. With a free personal team, remove the iCloud capability: the app falls back to a local-only store automatically.
5. Run on device, then in **Shortcuts → Automation → + → Transaction** pick your cards, choose **Run Immediately**, and add the **Log Apple Pay Transaction** action:
   Amount → *Shortcut Input › Amount*, Merchant → *Merchant*, Card Name or Last 4 → *Card or Pass*. Turn off *Notify When Run*.

## Folder layout

```
Worthful/
  App/WorthfulApp.swift
  Models/            Space, FinancialAccount, Transaction, BudgetCategory, AssetHolding, SavingsGoal (+ GoalContribution),
                     RecurringRule, NetWorthSnapshot, ModelEnums
  Engine/            MoneyMath, CalendarMath, PaydayCycleCalculator (+ BudgetMath), CreditCardCycleCalculator,
                     SpendingPace, RecurrenceSchedule, RecurringBillsEngine, GoalProjection, GoalsEngine, IOUEngine,
                     NetWorthEngine, RebalancingEngine, SpaceBudgetEngine
  Persistence/       WorthfulModelContainer, Ledger, SampleDataSeeder
  Intents/           LogApplePayTransactionIntent, ApplePayLoggingService, CardMatcher, AmountTextParser
  Notifications/     BillReminderScheduler (+ notification actions, background refresh)
  Views/             DashboardView, Dashboard/ (ring, chart, cards), QuickAdd/, Bills/, Goals/, IOUs/, NetWorth/
WorthfulTests/       Payday, credit-card, budget/money, pace, quick-add, recurring, goals/IOU, net worth/rebalancing,
                     parser/matcher/intent tests
```

Sample data is only created when the store is empty. If you ran an earlier phase, delete the app (or the sample Spaces) once to get the sample recurring bills.

## Key conventions

- Money is `Decimal` only. Create constants with `.money("49.99")`, never float literals.
- `Transaction.amount` is positive in the original currency; `kind` gives direction; `baseAmount` is frozen at entry with `exchangeRateToBase`.
- Account balances are in the Space's base currency. Assets are positive, debts (credit cards, loans you owe) negative.
- Unknown FX rates, unmatched cards and uncategorized Apple Pay purchases set `needsReview = true` rather than failing.
