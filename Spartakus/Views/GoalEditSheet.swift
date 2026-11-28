import SwiftUI
import StrainCore

/// Adds or edits a goal: measure, category or sport, target value and period, with today's progress as a preview.
struct GoalEditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private let original: Goal?
    @State private var measure: TrainingMeasure
    @State private var filter: TrainingFilter
    @State private var period: GoalPeriod
    /// In the unit the field shows (minutes or hours, kilometres).
    @State private var amount: Double?
    @State private var confirmDelete = false
    @State private var newGoal = Goal(measure: .count, filter: .all, target: 0, period: .week)

    init(goal: Goal?) {
        original = goal
        let measure = goal?.measure.trainingMeasure ?? .count
        let period = goal?.period ?? .week
        _measure = State(initialValue: measure)
        _filter = State(initialValue: goal?.filter ?? .all)
        _period = State(initialValue: period)
        _amount = State(initialValue: goal.map { Self.shown($0.target, measure: measure, period: period) })
    }

    private var draft: Goal {
        var goal = original ?? newGoal
        goal.measure = GoalMeasure(measure)
        goal.filter = filter
        goal.period = period
        goal.target = amount.map { Self.stored($0, measure: measure, period: period) } ?? 0
        return goal
    }

    var body: some View {
        let draft = draft
        Form {
            Section {
                Picker("Messgröße", selection: $measure) {
                    ForEach(TrainingMeasure.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Sportart", selection: $filter) {
                    Text("Alle Sportarten").tag(TrainingFilter.all)
                    Section("Kategorien") {
                        ForEach(categories, id: \.self) { Text($0.label).tag(TrainingFilter.category($0)) }
                    }
                    Section("Sportarten") {
                        ForEach(sports, id: \.self) { Text($0.label).tag(TrainingFilter.sport($0)) }
                    }
                }
                HStack {
                    Text("Zielwert")
                    Spacer()
                    TextField("0", value: $amount, format: .number)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 120)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    if let unit = GoalMeasure(measure).unit(period: period) { Text(unit).foregroundStyle(.secondary) }
                }
            } footer: {
                if GoalMeasure(measure).requiresFilter && filter == .all {
                    Text("Distanz nur mit Kategorie oder Sportart.")
                }
            }

            Section {
                Picker("Zeitraum", selection: $period) {
                    ForEach(GoalPeriod.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if draft.isValid, let progress = GoalProgress(draft, trainings: model.trainings, today: model.today) {
                Section { preview(progress) }
            }

            if original != nil {
                Section {
                    Button("Ziel löschen", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(original == nil ? "Neues Ziel" : "Ziel bearbeiten")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Sichern") {
                    dismiss()
                    Task { await model.save(goal: draft) }
                }
                .disabled(!draft.isValid)
            }
        }
        .confirmationDialog("Ziel löschen?", isPresented: $confirmDelete) {
            Button("Löschen", role: .destructive) {
                guard let original else { return }
                dismiss()
                Task { await model.delete(goal: original) }
            }
        } message: {
            Text("Das Ziel verschwindet auf allen Geräten.")
        }
    }

    private func preview(_ progress: GoalProgress) -> some View {
        let goalMeasure = progress.goal.measure
        return VStack(alignment: .leading, spacing: 6) {
            Text("Stand \(currentLabel)").font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text(goalMeasure.amount(progress.value, period: period)).font(.title3.bold().monospacedDigit())
                Spacer()
                Text("\(Int((progress.fraction * 100).rounded())) %").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            GoalProgressBar(progress: progress)
            Text(previewDetail(progress)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func previewDetail(_ progress: GoalProgress) -> String {
        let goalMeasure = progress.goal.measure
        let previous = "\(period.previousLabel) gesamt \(goalMeasure.amount(progress.previousValue, period: period))"
        guard !progress.isReached else { return "\(previous) · erreicht" }
        let left = progress.daysLeft == 0 ? "heute" : "in \(GoalProgress.days(progress.daysLeft))"
        return "\(previous) · es fehlen \(goalMeasure.amount(progress.remaining, period: period)) \(left)"
    }

    private var currentLabel: String {
        switch period {
        case .day: "heute"
        case .week: "diese Woche"
        case .month: model.today.date.formatted(.dateTime.month(.wide))
        case .year: "\(model.today.year)"
        }
    }

    private var categories: [ActivityCategory] {
        let used = TrainingFilter.options(for: model.trainings).categories
        return used + ActivityCategory.allCases.filter { !used.contains($0) }
    }

    /// The sports of the user's trainings, plus the goal's own if none of them has it.
    private var sports: [ActivityType] {
        let used = TrainingFilter.options(for: model.trainings).sports
        guard case let .sport(current) = filter, !used.contains(current) else { return used }
        return used + [current]
    }

    private static func shown(_ target: Double, measure: TrainingMeasure, period: GoalPeriod) -> Double {
        target / unitFactor(measure, period: period)
    }

    private static func stored(_ amount: Double, measure: TrainingMeasure, period: GoalPeriod) -> Double {
        amount * unitFactor(measure, period: period)
    }

    private static func unitFactor(_ measure: TrainingMeasure, period: GoalPeriod) -> Double {
        switch measure {
        case .duration: period == .day ? 60 : 3600
        case .distance: 1000
        case .effort, .energy, .count: 1
        }
    }
}
