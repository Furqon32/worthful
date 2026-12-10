import SwiftData
import SwiftUI

/// Create or edit a recurring bill, subscription, income or transfer.
struct RecurringRuleEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let space: Space
    let rule: RecurringRule?

    @State private var name: String
    @State private var kind: TransactionKind
    @State private var amountText: String
    @State private var currencyCode: String
    @State private var account: FinancialAccount?
    @State private var destination: FinancialAccount?
    @State private var category: BudgetCategory?
    @State private var note: String

    @State private var frequency: RecurrenceFrequency
    @State private var interval: Int
    @State private var nextDue: Date
    @State private var hasEndDate: Bool
    @State private var endDate: Date
    @State private var weekendAdjustment: WeekendAdjustment
    @State private var isActive: Bool

    @State private var autoPost: Bool
    @State private var remindersEnabled: Bool
    @State private var reminderDaysBefore: Int
    @State private var reminderTime: Date

    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?

    /// Snapshot of the schedule fields, to tell whether the schedule must be re-anchored on save.
    private struct ScheduleFields: Equatable {
        var frequency: RecurrenceFrequency
        var interval: Int
        var nextDue: Date
        var hasEndDate: Bool
        var endDate: Date
        var weekendAdjustment: WeekendAdjustment
    }

    private let originalSchedule: ScheduleFields?

    init(space: Space, rule: RecurringRule?) {
        self.space = space
        self.rule = rule
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)

        _name = State(initialValue: rule?.name ?? "")
        _kind = State(initialValue: rule?.kind ?? .expense)
        _amountText = State(initialValue: rule.map { $0.amount.description } ?? "")
        _currencyCode = State(initialValue: rule?.currencyCode ?? space.baseCurrencyCode)
        _account = State(initialValue: rule?.account
            ?? space.activeAccounts.first { $0.accountType == .debitCard }
            ?? space.activeAccounts.first)
        _destination = State(initialValue: rule?.transferToAccount)
        _category = State(initialValue: rule?.category)
        _note = State(initialValue: rule?.note ?? "")

        // Show the unadjusted next date so re-anchoring keeps e.g. "day 31".
        let schedule = rule?.schedule(calendar: calendar)
        let next = schedule.map { $0.unadjustedOccurrence(at: rule?.nextIndex ?? 0) } ?? today
        let frequency = rule?.frequency ?? .monthly
        let interval = rule?.interval ?? 1
        let hasEnd = rule?.endDate != nil
        let end = rule?.endDate ?? (calendar.date(byAdding: .year, value: 1, to: today) ?? today)
        let weekend = rule?.weekendAdjustment ?? .none

        _frequency = State(initialValue: frequency)
        _interval = State(initialValue: interval)
        _nextDue = State(initialValue: next)
        _hasEndDate = State(initialValue: hasEnd)
        _endDate = State(initialValue: end)
        _weekendAdjustment = State(initialValue: weekend)
        _isActive = State(initialValue: rule?.isActive ?? true)

        _autoPost = State(initialValue: rule?.autoPost ?? false)
        _remindersEnabled = State(initialValue: rule?.remindersEnabled ?? true)
        _reminderDaysBefore = State(initialValue: rule?.reminderDaysBefore ?? 1)
        _reminderTime = State(initialValue: calendar.date(
            bySettingHour: rule?.reminderHour ?? 9, minute: rule?.reminderMinute ?? 0, second: 0, of: today
        ) ?? today)

        originalSchedule = rule.map { _ in
            ScheduleFields(frequency: frequency, interval: interval, nextDue: next,
                           hasEndDate: hasEnd, endDate: end, weekendAdjustment: weekend)
        }
    }

    // MARK: Derived

    private var parsedAmount: Decimal? {
        guard let parsed = AmountTextParser.parse(amountText), parsed.value != 0 else { return nil }
        return MoneyMath.round(abs(parsed.value), currencyCode: currencyCode)
    }

    private var currencies: [String] {
        var result = [space.baseCurrencyCode]
        for code in space.exchangeRates.keys.sorted() + [currencyCode] where !result.contains(code) {
            result.append(code)
        }
        return result
    }

    private var categories: [BudgetCategory] {
        let wanted: CategoryKind = kind == .income ? .income : .expense
        return (space.categories ?? []).filter { !$0.isArchived && $0.kind == wanted }.sorted { $0.sortOrder < $1.sortOrder }
    }

    private var currentSchedule: ScheduleFields {
        ScheduleFields(frequency: frequency, interval: interval, nextDue: Calendar.current.startOfDay(for: nextDue),
                       hasEndDate: hasEndDate, endDate: Calendar.current.startOfDay(for: endDate),
                       weekendAdjustment: weekendAdjustment)
    }

    private var previewSchedule: RecurrenceSchedule {
        RecurrenceSchedule(
            frequency: frequency,
            interval: interval,
            anchor: nextDue,
            endDate: hasEndDate ? endDate : nil,
            weekendAdjustment: weekendAdjustment,
            weekendWeekdays: Set(space.weekendWeekdays)
        )
    }

    private var validationMessage: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Add a name." }
        if parsedAmount == nil { return "Enter an amount above zero." }
        guard let account else { return "Choose an account." }
        if kind == .transfer, destination == nil || destination?.persistentModelID == account.persistentModelID {
            return "Choose a different account to transfer to."
        }
        if hasEndDate, Calendar.current.startOfDay(for: endDate) < Calendar.current.startOfDay(for: nextDue) {
            return "The end date is before the next due date."
        }
        return nil
    }

    // MARK: Body

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (e.g. Rent, Netflix)", text: $name)
                        .textInputAutocapitalization(.words)
                    Picker("Type", selection: $kind) {
                        Text("Bill").tag(TransactionKind.expense)
                        Text("Income").tag(TransactionKind.income)
                        Text("Transfer").tag(TransactionKind.transfer)
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        TextField("Amount", text: $amountText)
                            .keyboardType(.decimalPad)
                        Picker("Currency", selection: $currencyCode) {
                            ForEach(currencies, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    if currencyCode != space.baseCurrencyCode, space.exchangeRate(toBaseFrom: currencyCode) == nil {
                        Label("No \(currencyCode) rate saved in this Space yet; totals will treat it 1:1 until you add one.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Section("Accounts") {
                    Picker(kind == .transfer ? "From" : (kind == .income ? "Paid into" : "Paid from"), selection: $account) {
                        ForEach(space.activeAccounts) { account in
                            Label(account.name, systemImage: account.accountType.systemImage).tag(Optional(account))
                        }
                    }
                    if kind == .transfer {
                        Picker("To", selection: $destination) {
                            Text("Choose…").tag(FinancialAccount?.none)
                            ForEach(space.activeAccounts.filter { $0.persistentModelID != account?.persistentModelID }) { account in
                                Label(account.name, systemImage: account.accountType.systemImage).tag(Optional(account))
                            }
                        }
                    } else {
                        Picker("Category", selection: $category) {
                            Text("None").tag(BudgetCategory?.none)
                            ForEach(categories) { category in
                                Label(category.name, systemImage: category.symbolName).tag(Optional(category))
                            }
                        }
                    }
                }

                Section {
                    Picker("Repeats", selection: $frequency) {
                        ForEach(RecurrenceFrequency.allCases) { frequency in
                            Text(frequency.displayName).tag(frequency)
                        }
                    }
                    Stepper(value: $interval, in: 1...52) {
                        Text("Every \(interval == 1 ? "" : "\(interval) ")\(frequency.unitName(plural: interval != 1))")
                    }
                    DatePicker("Next due", selection: $nextDue, displayedComponents: .date)
                    Picker("If on a weekend", selection: $weekendAdjustment) {
                        ForEach(WeekendAdjustment.allCases) { Text($0.displayName).tag($0) }
                    }
                    Toggle("Ends", isOn: $hasEndDate)
                    if hasEndDate {
                        DatePicker("Last date", selection: $endDate, in: nextDue..., displayedComponents: .date)
                    }
                    if rule != nil {
                        Toggle("Active", isOn: $isActive)
                    }
                } header: {
                    Text("Schedule")
                } footer: {
                    let upcoming = previewSchedule.occurrences(from: nextDue, through: previewSchedule.calendar.addingDays(400, to: nextDue)).prefix(3)
                    Text(previewSchedule.summary + (upcoming.isEmpty ? "" : ". Next: " + upcoming.map {
                        $0.formatted(.dateTime.day().month(.abbreviated).year())
                    }.joined(separator: ", ")))
                }

                Section {
                    Toggle("Log automatically on the due date", isOn: $autoPost)
                    Toggle("Remind me", isOn: $remindersEnabled)
                    if remindersEnabled {
                        Stepper(value: $reminderDaysBefore, in: 0...14) {
                            Text(reminderDaysBefore == 0 ? "On the due day"
                                 : reminderDaysBefore == 1 ? "1 day before" : "\(reminderDaysBefore) days before")
                        }
                        DatePicker("At", selection: $reminderTime, displayedComponents: .hourAndMinute)
                    }
                } header: {
                    Text("Automation")
                } footer: {
                    Text(autoPost
                         ? "Worthful logs it when you open the app or during background refresh, even if it's been a few days."
                         : "You'll mark it paid yourself: swipe in the list, tap Pay on the dashboard, or use the reminder's Mark as Paid button.")
                }

                Section("Note") {
                    TextField("Optional", text: $note, axis: .vertical)
                        .lineLimit(1...4)
                }

                if rule != nil {
                    Section {
                        Button("Delete", role: .destructive) { isConfirmingDelete = true }
                    } footer: {
                        Text("Transactions already logged from this item are kept.")
                    }
                }
            }
            .navigationTitle(rule == nil ? "New Recurring" : "Edit Recurring")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(validationMessage != nil)
                }
                ToolbarItem(placement: .bottomBar) {
                    if let validationMessage {
                        Text(validationMessage).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .onChange(of: kind) { _, newKind in
                if newKind == .transfer {
                    category = nil
                } else if let category, category.kind != (newKind == .income ? .income : .expense) {
                    self.category = nil
                }
            }
            .confirmationDialog("Delete this recurring item?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { delete() }
            }
            .alert(
                "Couldn't Save",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: Actions

    private func save() {
        guard validationMessage == nil, let amount = parsedAmount, let account else { return }
        let calendar = Calendar.current
        let target: RecurringRule
        if let rule {
            target = rule
        } else {
            target = RecurringRule(name: name, kind: kind, amount: amount, currencyCode: currencyCode,
                                   frequency: frequency, interval: interval, anchorDate: nextDue)
            modelContext.insert(target)
            target.space = space
        }

        target.name = name.trimmingCharacters(in: .whitespaces)
        target.kind = kind
        target.amount = amount
        target.currencyCode = currencyCode
        target.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        target.account = account
        target.transferToAccount = kind == .transfer ? destination : nil
        target.category = kind == .transfer ? nil : category
        target.isActive = isActive
        target.autoPost = autoPost
        target.remindersEnabled = remindersEnabled
        target.reminderDaysBefore = reminderDaysBefore
        target.reminderHour = calendar.component(.hour, from: reminderTime)
        target.reminderMinute = calendar.component(.minute, from: reminderTime)

        // Re-anchor only for new rules or real schedule changes, so paid history and day-31 anchors survive edits.
        if rule == nil || originalSchedule != currentSchedule {
            target.frequency = frequency
            target.interval = interval
            target.anchorDate = calendar.startOfDay(for: nextDue)
            target.endDate = hasEndDate ? calendar.startOfDay(for: endDate) : nil
            target.weekendAdjustment = weekendAdjustment
            target.nextIndex = 0
        }

        do {
            try modelContext.save()
            Task { await BillsMaintenance.run(in: modelContext) }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete() {
        guard let rule else { return }
        modelContext.delete(rule)
        do {
            try modelContext.save()
            Task { await BillsMaintenance.refreshReminders(in: modelContext) }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
