import SwiftData
import SwiftUI

extension GoalStatus {
    var color: Color {
        switch self {
        case .completed: .green
        case .onTrack: .green
        case .behind: .orange
        case .noDeadline: .blue
        case .stalled: .secondary
        }
    }
}

/// Circular progress ring used across the goal screens.
struct GoalRing: View {
    let progress: Decimal
    let tint: Color
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.15), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress.uiFraction)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth, value: progress)
        }
    }
}

struct GoalRow: View {
    let goal: SavingsGoal

    var body: some View {
        let code = goal.baseCurrencyCode
        let projection = goal.projection()
        let tint = Color(hex: goal.colorHex)

        HStack(spacing: 14) {
            ZStack {
                GoalRing(progress: goal.progress, tint: tint, lineWidth: 5)
                Image(systemName: goal.symbolName)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text(goal.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("\(goal.currentAmount.formattedCurrency(code)) of \(goal.targetAmount.formattedCurrency(code))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                Text(goal.progress.formatted(.percent.precision(.fractionLength(0))))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                Text(projection.status.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(projection.status.color)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct GoalsListView: View {
    @Environment(\.modelContext) private var modelContext
    let space: Space
    @State private var isCreating = false

    var body: some View {
        let goals = space.goals ?? []
        let active = goals.filter { !$0.isArchived && !$0.isCompleted }.sorted { $0.progress > $1.progress }
        let completed = goals.filter { !$0.isArchived && $0.isCompleted }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        let archived = goals.filter(\.isArchived)
        let code = space.baseCurrencyCode
        let activeTotal = MoneyMath.sum(active.map(\.currentAmount))
        let activeTarget = MoneyMath.sum(active.map(\.targetAmount))

        List {
            if !active.isEmpty {
                Section {
                    LabeledContent("Saved toward goals", value: activeTotal.formattedCurrency(code))
                    LabeledContent("Still to go", value: max(0, activeTarget - activeTotal).formattedCurrency(code))
                }
                Section("In Progress") {
                    ForEach(active) { goal in
                        NavigationLink { GoalDetailView(goal: goal) } label: { GoalRow(goal: goal) }
                    }
                }
            }
            if !completed.isEmpty {
                Section("Completed") {
                    ForEach(completed) { goal in
                        NavigationLink { GoalDetailView(goal: goal) } label: { GoalRow(goal: goal) }
                    }
                }
            }
            if !archived.isEmpty {
                Section("Archived") {
                    ForEach(archived) { goal in
                        NavigationLink { GoalDetailView(goal: goal) } label: { GoalRow(goal: goal) }
                    }
                }
            }
        }
        .overlay {
            if goals.isEmpty {
                ContentUnavailableView {
                    Label("No Goals Yet", systemImage: "target")
                } description: {
                    Text("Set a target, then add money as you save to see when you'll get there.")
                } actions: {
                    Button("New Goal") { isCreating = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Goals")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Goal", systemImage: "plus") { isCreating = true }
            }
        }
        .sheet(isPresented: $isCreating) {
            GoalEditor(space: space, goal: nil)
        }
    }
}
