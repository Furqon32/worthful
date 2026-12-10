import SwiftData
import SwiftUI

/// All recurring bills, subscriptions, income and transfers for a Space.
/// Swipe right to log as paid, left to skip; long-press for a different amount, edit or delete.
struct BillsListView: View {
    @Environment(\.modelContext) private var modelContext
    let space: Space

    @State private var editorTarget: EditorTarget?
    @State private var customAmountRule: RecurringRule?
    @State private var customAmountText = ""
    @State private var errorMessage: String?

    private struct ScheduledRule: Identifiable {
        let rule: RecurringRule
        let due: Date
        var id: PersistentIdentifier { rule.persistentModelID }
    }

    fileprivate enum EditorTarget: Identifiable {
        case new
        case edit(RecurringRule)

        var id: String {
            switch self {
            case .new: "new"
            case .edit(let rule): rule.uuid.uuidString
            }
        }

        var rule: RecurringRule? {
            if case .edit(let rule) = self { return rule }
            return nil
        }
    }

    var body: some View {
        let now = Date.now
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let cycle = space.paydayCalculator(calendar: calendar).cycle(containing: now)
        let rules = (space.recurringRules ?? []).sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        let scheduled = rules
            .compactMap { rule in rule.nextDueDate(calendar: calendar).map { ScheduledRule(rule: rule, due: $0) } }
            .sorted { $0.due < $1.due }
        let overdue = scheduled.filter { $0.due < today }
        let beforePayday = scheduled.filter { $0.due >= today && $0.due < cycle.end }
        let later = scheduled.filter { $0.due >= cycle.end }
        let inactive = rules.filter { $0.nextDueDate(calendar: calendar) == nil }
        let code = space.baseCurrencyCode
        let activeRules = rules.filter(\.isActive)
        let monthlyBills = MoneyMath.sum(activeRules.filter { $0.kind == .expense }.map { RecurringBillsEngine.monthlyEquivalent(of: $0) })
        let monthlyIncome = MoneyMath.sum(activeRules.filter { $0.kind == .income }.map { RecurringBillsEngine.monthlyEquivalent(of: $0) })

        List {
            if !rules.isEmpty {
                Section {
                    LabeledContent("Reserved before payday",
                                   value: RecurringBillsEngine.committedUpcoming(in: space, cycle: cycle, asOf: now).formattedCurrency(code))
                    LabeledContent("Bills per month", value: monthlyBills.formattedCurrency(code))
                    if monthlyIncome > 0 {
                        LabeledContent("Recurring income per month", value: monthlyIncome.formattedCurrency(code))
                    }
                } footer: {
                    Text("Unpaid bills due before payday are set aside from safe-to-spend.")
                }
            }

            if !overdue.isEmpty {
                Section("Overdue") {
                    ForEach(overdue) { row($0.rule, due: $0.due, now: now) }
                }
            }

            if !beforePayday.isEmpty {
                Section("Before Payday") {
                    ForEach(beforePayday) { row($0.rule, due: $0.due, now: now) }
                }
            }

            if !later.isEmpty {
                Section("Later") {
                    ForEach(later) { row($0.rule, due: $0.due, now: now) }
                }
            }

            if !inactive.isEmpty {
                Section("Paused & Ended") {
                    ForEach(inactive) { rule in
                        BillRow(rule: rule, dueDate: nil, asOf: now)
                            .contentShape(Rectangle())
                            .onTapGesture { editorTarget = .edit(rule) }
                            .swipeActions(edge: .trailing) { deleteButton(rule) }
                    }
                }
            }
        }
        .overlay {
            if rules.isEmpty {
                ContentUnavailableView {
                    Label("No Recurring Items", systemImage: "calendar.badge.clock")
                } description: {
                    Text("Add rent, subscriptions, loan payments or salary to plan ahead and get reminders.")
                } actions: {
                    Button("Add Recurring Item") { editorTarget = .new }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Recurring")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add", systemImage: "plus") { editorTarget = .new }
            }
        }
        .sheet(item: $editorTarget) { target in
            RecurringRuleEditor(space: space, rule: target.rule)
        }
        .alert(
            "Amount Paid",
            isPresented: Binding(get: { customAmountRule != nil }, set: { if !$0 { customAmountRule = nil } })
        ) {
            TextField("Amount", text: $customAmountText)
                .keyboardType(.decimalPad)
            Button("Log") {
                if let rule = customAmountRule,
                   let parsed = AmountTextParser.parse(customAmountText), parsed.value != 0 {
                    markPaid(rule, amount: abs(parsed.value))
                }
                customAmountRule = nil
            }
            Button("Cancel", role: .cancel) { customAmountRule = nil }
        } message: {
            Text("Enter what you actually paid this time, in \(customAmountRule?.currencyCode ?? code).")
        }
        .alert(
            "Something Went Wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func row(_ rule: RecurringRule, due: Date, now: Date) -> some View {
        BillRow(rule: rule, dueDate: due, asOf: now)
            .contentShape(Rectangle())
            .onTapGesture { editorTarget = .edit(rule) }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button(rule.kind == .income ? "Received" : "Paid", systemImage: "checkmark") {
                    markPaid(rule, amount: nil)
                }
                .tint(.green)
            }
            .swipeActions(edge: .trailing) {
                Button("Skip", systemImage: "forward.end") { skip(rule) }
                    .tint(.orange)
                deleteButton(rule)
            }
            .contextMenu {
                Button("Paid a Different Amount…", systemImage: "pencil") {
                    customAmountText = rule.amount.description
                    customAmountRule = rule
                }
                Button("Skip This One", systemImage: "forward.end") { skip(rule) }
                Button("Edit", systemImage: "slider.horizontal.3") { editorTarget = .edit(rule) }
                Divider()
                deleteButton(rule)
            }
    }

    private func deleteButton(_ rule: RecurringRule) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) {
            modelContext.delete(rule)
            persist()
        }
    }

    private func markPaid(_ rule: RecurringRule, amount: Decimal?) {
        do {
            try RecurringBillsEngine.markNextPaid(rule, amount: amount, in: modelContext)
            refreshReminders()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func skip(_ rule: RecurringRule) {
        do {
            try RecurringBillsEngine.skipNext(rule, in: modelContext)
            refreshReminders()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func persist() {
        do {
            try modelContext.save()
            refreshReminders()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshReminders() {
        Task { await BillsMaintenance.refreshReminders(in: modelContext) }
    }
}
