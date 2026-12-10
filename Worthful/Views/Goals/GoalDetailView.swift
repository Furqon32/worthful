import SwiftData
import SwiftUI

struct GoalDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let goal: SavingsGoal

    @State private var contributionMode: ContributionSheet.Mode?
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?

    var body: some View {
        let code = goal.baseCurrencyCode
        let projection = goal.projection()
        let tint = Color(hex: goal.colorHex)

        ScrollView {
            VStack(spacing: 16) {
                header(code: code, projection: projection, tint: tint)
                actionButtons(tint: tint)
                statsGrid(code: code, projection: projection)
                if let linked = goal.linkedAccount {
                    Label("Money lives in \(linked.name) · \(linked.balance().formattedCurrency(code))", systemImage: "link")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                historyCard(code: code)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(goal.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Edit", systemImage: "pencil") { isEditing = true }
                    Button(goal.isArchived ? "Unarchive" : "Archive", systemImage: "archivebox") {
                        goal.isArchived.toggle()
                        save()
                    }
                    Divider()
                    Button("Delete Goal", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(item: $contributionMode) { mode in
            ContributionSheet(goal: goal, mode: mode)
        }
        .sheet(isPresented: $isEditing) {
            if let space = goal.space {
                GoalEditor(space: space, goal: goal)
            }
        }
        .confirmationDialog(
            "Delete “\(goal.name)”?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Goal", role: .destructive) {
                modelContext.delete(goal)
                save()
                dismiss()
            }
        } message: {
            Text("Its contribution history is deleted too. Transfers it created stay in your accounts.")
        }
        .alert(
            "Something Went Wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .sensoryFeedback(.success, trigger: goal.isCompleted) { old, new in !old && new }
    }

    private func header(code: String, projection: GoalProjection, tint: Color) -> some View {
        VStack(spacing: 12) {
            ZStack {
                GoalRing(progress: goal.progress, tint: tint, lineWidth: 16)
                VStack(spacing: 4) {
                    Image(systemName: goal.isCompleted ? "checkmark.seal.fill" : goal.symbolName)
                        .font(.title2)
                        .foregroundStyle(tint)
                    Text(goal.progress.formatted(.percent.precision(.fractionLength(0))))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(projection.status.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(projection.status.color)
                }
            }
            .frame(width: 200, height: 200)

            Text("\(goal.currentAmount.formattedCurrency(code)) of \(goal.targetAmount.formattedCurrency(code))")
                .font(.headline)
                .monospacedDigit()
            if let completedAt = goal.completedAt {
                Text("Reached on \(completedAt.formatted(date: .abbreviated, time: .omitted)) 🎉")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private func actionButtons(tint: Color) -> some View {
        HStack(spacing: 12) {
            Button {
                contributionMode = .deposit
            } label: {
                Label("Add Money", systemImage: "plus.circle.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(tint)

            Button {
                contributionMode = .withdrawal
            } label: {
                Label("Withdraw", systemImage: "minus.circle").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(goal.currentAmount <= 0)
        }
        .controlSize(.large)
    }

    private func statsGrid(code: String, projection: GoalProjection) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            stat("Remaining", projection.remaining.formattedCurrency(code))
            stat("Saving per month", projection.averageMonthlyContribution.formattedCurrency(code),
                 caption: "last 3 months")
            stat("Projected finish",
                 projection.projectedCompletion?.formatted(.dateTime.month(.abbreviated).year()) ?? "—",
                 caption: projection.projectedCompletion == nil ? "add money to project" : nil)
            if let targetDate = goal.targetDate {
                stat("Needed per month",
                     (projection.requiredMonthly ?? 0).formattedCurrency(code),
                     caption: "to hit \(targetDate.formatted(.dateTime.month(.abbreviated).year()))")
            } else {
                stat("Target date", "None", caption: "set one in Edit")
            }
        }
    }

    private func stat(_ title: String, _ value: String, caption: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let caption {
                Text(caption).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func historyCard(code: String) -> some View {
        DashboardCard("History", systemImage: "clock.arrow.circlepath") {
            let contributions = goal.sortedContributions
            if contributions.isEmpty && goal.savedAmount == 0 {
                Text("No money added yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(contributions) { contribution in
                        contributionRow(contribution, code: code)
                            .contextMenu {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    do {
                                        try GoalsEngine.delete(contribution, in: modelContext)
                                    } catch {
                                        errorMessage = error.localizedDescription
                                    }
                                }
                            }
                        Divider()
                    }
                    if goal.savedAmount != 0 {
                        HStack {
                            Text("Starting amount").font(.subheadline)
                            Spacer()
                            Text(goal.savedAmount.formattedCurrency(code))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                        }
                        .padding(.vertical, 10)
                    }
                }
            }
        }
    }

    private func contributionRow(_ contribution: GoalContribution, code: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: contribution.amount >= 0 ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                .foregroundStyle(contribution.amount >= 0 ? Color.green : Color.orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(contribution.note.isEmpty ? (contribution.amount >= 0 ? "Added" : "Withdrew") : contribution.note)
                    .font(.subheadline)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(contribution.date.formatted(date: .abbreviated, time: .omitted))
                    if contribution.transaction != nil {
                        Image(systemName: "arrow.left.arrow.right").accessibilityLabel("Moved between accounts")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Text((contribution.amount >= 0 ? "+" : "") + contribution.amount.formattedCurrency(code))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(contribution.amount >= 0 ? Color.green : Color.primary)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func save() {
        do {
            try modelContext.save()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
