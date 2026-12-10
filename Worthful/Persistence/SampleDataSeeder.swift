import Foundation
import SwiftData

/// Fills an empty store with two realistic Spaces so the app opens ready to test.
///
/// iCloud note: seeding runs once per device (UserDefaults flag) and only when the store
/// has no Spaces. On a second device, launch it after iCloud has synced, or delete the
/// duplicate sample Space there.
@MainActor
enum SampleDataSeeder {
    static let didSeedKey = "worthful.didSeedSampleData"

    static func seedIfNeeded(
        in context: ModelContext,
        defaults: UserDefaults = .standard,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        guard !defaults.bool(forKey: didSeedKey) else { return }
        let existing = (try? context.fetchCount(FetchDescriptor<Space>())) ?? 0
        guard existing == 0 else {
            defaults.set(true, forKey: didSeedKey)
            return
        }
        seed(in: context, now: now, calendar: calendar)
        do {
            try context.save()
            defaults.set(true, forKey: didSeedKey)
        } catch {
            context.rollback()
        }
    }

    static func seed(in context: ModelContext, now: Date, calendar: Calendar) {
        seedPersonal(in: context, now: now, calendar: calendar)
        seedSideHustle(in: context, now: now, calendar: calendar)
        seedNetWorthHistory(in: context, now: now, calendar: calendar)
    }

    /// Sample net worth history: a point every 3 days for ~10 weeks. Account balances are real
    /// (from the sample transactions); investments drift from cost basis up to today's value.
    private static func seedNetWorthHistory(in context: ModelContext, now: Date, calendar: Calendar) {
        let spaces = (try? context.fetch(FetchDescriptor<Space>())) ?? []
        let span = 72
        for space in spaces {
            let code = space.baseCurrencyCode
            let holdings = space.holdings ?? []
            let cost = MoneyMath.sum(holdings.map { $0.costBasis(currencyCode: code) })
            let market = space.totalHoldingsValue
            for daysBack in stride(from: span, through: 3, by: -3) {
                let date = calendar.startOfDay(for: calendar.addingDays(-daysBack, to: now))
                let endOfDay = calendar.addingDays(1, to: date).addingTimeInterval(-1)
                let accounts = NetWorthEngine.breakdown(for: space, asOf: endOfDay)
                let progress = Decimal(span - daysBack) / Decimal(span)
                let investments = MoneyMath.round(cost + (market - cost) * progress, currencyCode: code)
                let snapshot = NetWorthSnapshot(date: date, assets: accounts.assets, liabilities: accounts.liabilities,
                                                investments: investments, currencyCode: code)
                context.insert(snapshot)
                snapshot.space = space
            }
        }
    }

    // MARK: - Personal (SAR, payday 27th, Fri/Sat weekend)

    private static func seedPersonal(in context: ModelContext, now: Date, calendar: Calendar) {
        func daysAgo(_ days: Int, hour: Int = 13) -> Date {
            let day = calendar.startOfDay(for: calendar.addingDays(-days, to: now))
            return calendar.date(byAdding: .hour, value: hour, to: day) ?? day
        }

        let space = Space(
            name: "Personal",
            baseCurrencyCode: "SAR",
            symbolName: "person.crop.circle.fill",
            sortOrder: 0,
            paydayDay: 27,
            shiftsPaydayOffWeekend: true,
            weekendWeekdays: [6, 7]
        )
        context.insert(space)
        space.exchangeRates = ["USD": .money("3.75"), "EUR": .money("4.05"), "AED": .money("1.0211")]
        space.allocationTargets = [.stocks: 50, .crypto: 10, .gold: 20, .funds: 20]

        let opened = daysAgo(75, hour: 0)

        let cash = makeAccount("Cash Wallet", type: .cashWallet, opening: 450, openedAt: opened, sortOrder: 0, space: space, context: context)
        let debit = makeAccount("Everyday Debit", type: .debitCard, opening: 8_200, openedAt: opened, sortOrder: 1, space: space, context: context) {
            $0.cardLast4 = "4821"
            $0.matchAliases = "Mada, Everyday"
        }
        let card = makeAccount("Rewards Visa", type: .creditCard, opening: -1_250, openedAt: opened, sortOrder: 2, space: space, context: context) {
            $0.cardLast4 = "9034"
            $0.matchAliases = "Visa Signature, Rewards"
            $0.creditLimit = 15_000
            $0.statementClosingDay = 20
            $0.paymentDueDay = 10
            $0.isDefaultForApplePay = true
        }
        let savings = makeAccount("High-Yield Savings", type: .savings, opening: 25_000, openedAt: opened, sortOrder: 3, space: space, context: context)
        makeAccount("Lent to Omar", type: .loanReceivable, opening: 1_500, openedAt: opened, sortOrder: 4, space: space, context: context) {
            $0.counterpartyName = "Omar"
            $0.settleByDate = calendar.addingDays(30, to: now)
        }
        let carLoan = makeAccount("Car Loan", type: .loanReceivable, opening: -42_000, openedAt: opened, sortOrder: 5, space: space, context: context) {
            $0.counterpartyName = "Auto Finance Co."
        }

        let groceries = makeCategory("Groceries", budget: 1_500, symbol: "cart", color: "#30D158", rollover: .surplusOnly,
                                     keywords: "danube, panda, tamimi, carrefour, lulu, othaim", order: 0, space: space, context: context)
        let dining = makeCategory("Dining", budget: 800, symbol: "fork.knife", color: "#FF9F0A", rollover: .surplusAndDeficit,
                                  keywords: "starbucks, mcdonald, kfc, albaik, cafe, coffee, restaurant", order: 1, space: space, context: context)
        let transport = makeCategory("Transport", budget: 600, symbol: "car", color: "#0A84FF", rollover: .none,
                                     keywords: "uber, careem, aldrees, sasco, petrol, fuel", order: 2, space: space, context: context)
        let bills = makeCategory("Bills & Utilities", budget: 900, symbol: "bolt", color: "#FFD60A", rollover: .none,
                                 keywords: "stc, mobily, zain, electricity, netflix, spotify, icloud", order: 3, space: space, context: context)
        let shopping = makeCategory("Shopping", budget: 700, symbol: "bag", color: "#BF5AF2", rollover: .surplusOnly,
                                    keywords: "amazon, noon, ikea, jarir, extra", order: 4, space: space, context: context)
        let salary = makeCategory("Salary", kind: .income, budget: 0, symbol: "banknote", color: "#64D2FF", rollover: .none,
                                  keywords: "payroll, salary", order: 5, space: space, context: context)

        // Salaries on the last two effective paydays.
        let calculator = space.paydayCalculator(calendar: calendar)
        let currentCycle = calculator.cycle(containing: now)
        let previousCycle = calculator.previousCycle(before: currentCycle)
        for cycle in [previousCycle, currentCycle] {
            let payTime = calendar.date(byAdding: .hour, value: 9, to: cycle.start) ?? cycle.start
            Ledger.record(.income, amount: 14_000, date: payTime, merchant: "Payroll", account: debit,
                          category: salary, source: .sampleData, in: context)
        }

        let expenses: [(days: Int, amount: String, merchant: String, category: BudgetCategory, account: FinancialAccount, currency: String?)] = [
            (0, "18.00", "Starbucks", dining, card, nil),
            (1, "212.35", "Danube", groceries, card, nil),
            (2, "34.00", "Careem", transport, debit, nil),
            (3, "49.99", "Amazon.com", shopping, card, "USD"),
            (4, "65.50", "Albaik", dining, cash, nil),
            (6, "150.00", "Aldrees Petrol", transport, card, nil),
            (8, "389.10", "Panda", groceries, debit, nil),
            (10, "45.00", "Netflix", bills, card, nil),
            (12, "230.00", "STC", bills, debit, nil),
            (15, "27.00", "Cafe Nero", dining, card, "EUR"),
            (18, "498.75", "Carrefour", groceries, card, nil),
            (22, "120.00", "IKEA", shopping, card, nil),
            (26, "310.00", "Lulu Hypermarket", groceries, debit, nil),
            (33, "95.00", "Uber", transport, card, nil),
            (40, "640.00", "Jarir Bookstore", shopping, card, nil)
        ]
        for item in expenses {
            Ledger.record(.expense, amount: .money(item.amount), currencyCode: item.currency, date: daysAgo(item.days),
                          merchant: item.merchant, account: item.account, category: item.category,
                          source: .sampleData, in: context)
        }

        // Card payment and a savings transfer.
        Ledger.record(.transfer, amount: 1_250, date: daysAgo(14), merchant: "Card payment",
                      account: debit, transferTo: card, source: .sampleData, in: context)
        Ledger.record(.transfer, amount: 2_000, date: daysAgo(5), merchant: "Monthly savings",
                      account: debit, transferTo: savings, source: .sampleData, in: context)

        // Recurring bills, income and transfers (anchored in the past; progress starts at today).
        func monthlyAnchor(day: Int) -> Date {
            calendar.clampedDate(day: day, in: calendar.yearMonth(of: now).adding(months: -3))
        }
        let rules = RuleContext(space: space, context: context, now: now, calendar: calendar)
        makeRule("Salary", kind: .income, amount: 14_000, anchor: monthlyAnchor(day: 27), account: debit,
                 category: salary, autoPost: true, reminderDays: nil, weekend: .previousWeekday, in: rules)
        makeRule("STC Postpaid", kind: .expense, amount: .money("230"), anchor: monthlyAnchor(day: 15), account: debit,
                 category: bills, autoPost: false, reminderDays: 2, in: rules)
        makeRule("Netflix", kind: .expense, amount: .money("45"), anchor: monthlyAnchor(day: 10), account: card,
                 category: bills, autoPost: true, reminderDays: nil, in: rules)
        makeRule("iCloud+", kind: .expense, amount: .money("2.99"), currency: "USD", anchor: monthlyAnchor(day: 22), account: card,
                 category: bills, autoPost: true, reminderDays: nil, in: rules)
        makeRule("Car Loan Installment", kind: .transfer, amount: 1_800, anchor: monthlyAnchor(day: 5), account: debit,
                 transferTo: carLoan, autoPost: false, reminderDays: 3, weekend: .previousWeekday, in: rules)
        let gymAnchor = calendar.date(byAdding: .year, value: -1, to: calendar.addingDays(40, to: now)) ?? now
        makeRule("Gym Membership", kind: .expense, amount: 1_200, frequency: .yearly, anchor: gymAnchor, account: card,
                 category: shopping, autoPost: false, reminderDays: 7, in: rules)

        // Investments (prices in SAR).
        makeHolding("Vanguard S&P 500 ETF", ticker: "VOO", assetClass: .stocks, quantity: "12", cost: "1650", price: "1980.40", space: space, context: context)
        makeHolding("Bitcoin", ticker: "BTC", assetClass: .crypto, quantity: "0.045", cost: "210000", price: "355000", space: space, context: context)
        makeHolding("Gold 24K (grams)", ticker: "XAU", assetClass: .gold, quantity: "50", cost: "290", price: "382.75", space: space, context: context)
        makeHolding("Sukuk Income Fund", ticker: "", assetClass: .funds, quantity: "1000", cost: "10", price: "10.62", space: space, context: context)

        // Starting amounts plus three monthly contributions, so projections have a saving rate to work from.
        let monthlyDates = (1...3).reversed().map { calendar.date(byAdding: .month, value: -$0, to: now) ?? now }
        makeGoal("Emergency Fund", target: 60_000, saved: 19_000, contributions: monthlyDates.map { ($0, 2_000) },
                 targetDate: calendar.date(byAdding: .month, value: 12, to: now), symbol: "cross.case",
                 color: "#30D158", linkedTo: savings, space: space, context: context)
        makeGoal("New Laptop", target: 7_000, saved: 1_100, contributions: monthlyDates.map { ($0, 400) },
                 targetDate: calendar.date(byAdding: .month, value: 4, to: now), symbol: "laptopcomputer",
                 color: "#FF9F0A", linkedTo: nil, space: space, context: context)
    }

    // MARK: - Side Hustle (USD, payday 1st, Sat/Sun weekend)

    private static func seedSideHustle(in context: ModelContext, now: Date, calendar: Calendar) {
        let space = Space(
            name: "Side Hustle",
            baseCurrencyCode: "USD",
            symbolName: "briefcase.fill",
            sortOrder: 1,
            paydayDay: 1,
            shiftsPaydayOffWeekend: false,
            weekendWeekdays: [1, 7]
        )
        context.insert(space)
        space.exchangeRates = ["SAR": .money("0.2667"), "EUR": .money("1.08")]
        space.allocationTargets = [.stocks: 70, .funds: 30]

        let opened = calendar.addingDays(-60, to: now)
        let business = makeAccount("Business Debit", type: .debitCard, opening: 3_200, openedAt: opened, sortOrder: 0, space: space, context: context) {
            $0.cardLast4 = "1177"
            $0.matchAliases = "Business"
        }

        let software = makeCategory("Software", budget: 120, symbol: "laptopcomputer", color: "#5E5CE6", rollover: .none,
                                    keywords: "github, figma, notion, apple, openai, adobe", order: 0, space: space, context: context)
        let ads = makeCategory("Advertising", budget: 300, symbol: "megaphone", color: "#FF375F", rollover: .surplusOnly,
                               keywords: "meta, facebook, google ads, tiktok", order: 1, space: space, context: context)
        let clients = makeCategory("Client Payments", kind: .income, budget: 0, symbol: "person.2", color: "#64D2FF", rollover: .none,
                                   keywords: "stripe, paypal, wise", order: 2, space: space, context: context)

        Ledger.record(.income, amount: .money("1850.00"), date: calendar.addingDays(-9, to: now), merchant: "Stripe payout",
                      account: business, category: clients, source: .sampleData, in: context)
        Ledger.record(.expense, amount: .money("15.00"), date: calendar.addingDays(-7, to: now), merchant: "Figma",
                      account: business, category: software, source: .sampleData, in: context)
        Ledger.record(.expense, amount: .money("4.00"), date: calendar.addingDays(-6, to: now), merchant: "GitHub",
                      account: business, category: software, source: .sampleData, in: context)
        Ledger.record(.expense, amount: .money("120.00"), date: calendar.addingDays(-3, to: now), merchant: "Meta Ads",
                      account: business, category: ads, source: .sampleData, in: context)

        makeHolding("Total Market Index Fund", ticker: "VTI", assetClass: .funds, quantity: "8", cost: "245", price: "298.10", space: space, context: context)
    }

    // MARK: - Builders (insert first, then wire relationships)

    @discardableResult
    private static func makeAccount(
        _ name: String,
        type: AccountType,
        opening: Decimal,
        openedAt: Date,
        sortOrder: Int,
        space: Space,
        context: ModelContext,
        configure: (FinancialAccount) -> Void = { _ in }
    ) -> FinancialAccount {
        let account = FinancialAccount(name: name, accountType: type, openingBalance: opening, openingBalanceDate: openedAt, sortOrder: sortOrder)
        context.insert(account)
        account.space = space
        configure(account)
        return account
    }

    @discardableResult
    private static func makeCategory(
        _ name: String,
        kind: CategoryKind = .expense,
        budget: Decimal,
        symbol: String,
        color: String,
        rollover: RolloverPolicy,
        keywords: String,
        order: Int,
        space: Space,
        context: ModelContext
    ) -> BudgetCategory {
        let category = BudgetCategory(
            name: name,
            kind: kind,
            budgetPerCycle: budget,
            symbolName: symbol,
            colorHex: color,
            rolloverPolicy: rollover,
            merchantKeywords: keywords,
            sortOrder: order
        )
        context.insert(category)
        category.space = space
        return category
    }

    private static func makeHolding(
        _ name: String,
        ticker: String,
        assetClass: AssetClass,
        quantity: String,
        cost: String,
        price: String,
        space: Space,
        context: ModelContext
    ) {
        let holding = AssetHolding(
            name: name,
            ticker: ticker,
            assetClass: assetClass,
            quantity: .money(quantity),
            averageUnitCost: .money(cost),
            currentUnitPrice: .money(price)
        )
        context.insert(holding)
        holding.space = space
    }

    private struct RuleContext {
        let space: Space
        let context: ModelContext
        let now: Date
        let calendar: Calendar
    }

    private static func makeRule(
        _ name: String,
        kind: TransactionKind,
        amount: Decimal,
        currency: String? = nil,
        frequency: RecurrenceFrequency = .monthly,
        anchor: Date,
        account: FinancialAccount,
        transferTo: FinancialAccount? = nil,
        category: BudgetCategory? = nil,
        autoPost: Bool,
        reminderDays: Int?,
        weekend: WeekendAdjustment = .none,
        in rules: RuleContext
    ) {
        let rule = RecurringRule(
            name: name,
            kind: kind,
            amount: amount,
            currencyCode: currency ?? rules.space.baseCurrencyCode,
            frequency: frequency,
            anchorDate: anchor
        )
        rules.context.insert(rule)
        rule.space = rules.space
        rule.account = account
        rule.transferToAccount = transferTo
        rule.category = category
        rule.autoPost = autoPost
        rule.remindersEnabled = reminderDays != nil
        rule.reminderDaysBefore = reminderDays ?? 1
        rule.weekendAdjustment = weekend
        // Past (and today's) occurrences are already covered by the sample transactions.
        let tomorrow = rules.calendar.addingDays(1, to: rules.now)
        rule.nextIndex = rule.schedule(calendar: rules.calendar).firstIndex(onOrAfter: tomorrow) ?? 0
    }

    private static func makeGoal(
        _ name: String,
        target: Decimal,
        saved: Decimal,
        contributions: [(Date, Decimal)] = [],
        targetDate: Date?,
        symbol: String,
        color: String = "#0A84FF",
        linkedTo account: FinancialAccount? = nil,
        space: Space,
        context: ModelContext
    ) {
        let goal = SavingsGoal(name: name, targetAmount: target, savedAmount: saved, targetDate: targetDate,
                               symbolName: symbol, colorHex: color)
        context.insert(goal)
        goal.space = space
        goal.linkedAccount = account
        goal.createdAt = contributions.first?.0 ?? .now
        for (date, amount) in contributions {
            let contribution = GoalContribution(amount: amount, date: date)
            context.insert(contribution)
            contribution.goal = goal
        }
    }
}
