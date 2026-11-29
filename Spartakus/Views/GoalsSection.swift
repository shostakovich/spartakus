import SwiftUI
import SpartakusCore

/// The user's goals in the Training tab: progress with the even-pace mark, checks for count goals.
struct GoalsSection: View {
    @Environment(AppModel.self) private var model
    @State private var editing: GoalSheet?

    var body: some View {
        let progresses = model.goals.active.compactMap { GoalProgress($0, trainings: model.trainings, daylight: model.daylightByDay, today: model.today) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Ziele").font(.headline)
                Spacer()
                Button("Ziel", systemImage: "plus") { editing = .new }
                    .font(.subheadline)
            }
            if progresses.isEmpty {
                Panel {
                    Text("Noch keine Ziele").font(.subheadline.weight(.semibold))
                    Text("Zum Beispiel 15.000 km Radfahren pro Jahr, 3× Yoga pro Woche oder 30 min Tageslicht am Tag.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            ForEach(progresses, id: \.goal.id) { progress in
                Button { editing = .edit(progress.goal) } label: { GoalCard(progress: progress) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.top, 8)
        .sheet(item: $editing) { sheet in
            NavigationStack { GoalEditSheet(goal: sheet.goal) }
                #if os(macOS)
                .frame(minWidth: 460, minHeight: 560)
                #endif
        }
    }
}

private enum GoalSheet: Identifiable {
    case new
    case edit(Goal)

    var id: String {
        switch self {
        case .new: "new"
        case let .edit(goal): goal.id
        }
    }

    var goal: Goal? {
        switch self {
        case .new: nil
        case let .edit(goal): goal
        }
    }
}

struct GoalCard: View {
    let progress: GoalProgress

    var body: some View {
        Panel {
            HStack(alignment: .firstTextBaseline) {
                Text(progress.goal.title).font(.subheadline.weight(.semibold))
                Spacer()
                HStack(spacing: 4) {
                    if progress.isReached { Image(systemName: "checkmark") }
                    Text(amount)
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(progress.isReached ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            }
            if showsChecks {
                checks
            } else {
                GoalProgressBar(progress: progress)
            }
            if let detail = progress.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
        .contentShape(Rectangle())
    }

    /// "11.240 / 15.000 km", "2 / 3".
    private var amount: String {
        let measure = progress.goal.measure, period = progress.goal.period
        let unit = measure == .count ? nil : measure.unit(period: period)
        return ["\(measure.number(progress.value, period: period)) / \(measure.number(progress.target, period: period))", unit]
            .compactMap { $0 }.joined(separator: " ")
    }

    /// One check per training; a long row of them would no longer fit, so larger counts get the bar.
    private var showsChecks: Bool {
        progress.goal.measure == .count && max(progress.value, progress.target) <= 14
    }

    private var checks: some View {
        let done = Int(progress.value), slots = max(done, Int(progress.target.rounded(.up)))
        return HStack(spacing: 6) {
            ForEach(0..<slots, id: \.self) { index in
                Image(systemName: index < done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(index < done ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(done) von \(Format.number(progress.target))")
    }
}

/// The value as a bar, with a mark where an even pace would be today.
struct GoalProgressBar: View {
    let progress: GoalProgress

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(progress.isReached ? Color.green : Color.exertion)
                    .frame(width: width * min(1, max(0, progress.fraction)))
                if progress.goal.period != .day {
                    Rectangle()
                        .fill(.primary)
                        .frame(width: 2, height: 14)
                        .offset(x: min(width - 2, width * min(1, progress.expected / progress.target)))
                }
            }
        }
        .frame(height: 8)
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Int((progress.fraction * 100).rounded())) %")
    }
}

extension GoalProgress {
    /// What is left and the days remaining; for day goals the days of this week it was reached.
    var detail: String? {
        let measure = goal.measure, period = goal.period
        if period == .day {
            let today = isReached ? "Heute erreicht" : "Noch \(measure.amount(remaining, period: period)) heute"
            guard let week = reachedThisWeek else { return today }
            return "\(today) · diese Woche an \(week.reached) von \(week.of) Tagen erreicht"
        }
        let pace = "Soll bis heute \(measure.amount(expected, period: period))"
        if isReached { return daysLeft == 0 ? "Erreicht" : "Erreicht · noch \(daysLeft == 1 ? "1 Tag" : "\(daysLeft) Tage")" }
        let left = daysLeft == 0 ? "heute" : "in \(Self.days(daysLeft))"
        return "Noch \(measure.amount(remaining, period: period)) \(left) · \(pace)"
    }

    static func days(_ count: Int) -> String {
        count == 1 ? "1 Tag" : "\(count) Tagen"
    }
}

extension Goal {
    /// "Radfahren · Jahr"; without a filter the measure, e.g. "Dauer · Woche".
    var title: String {
        let subject = switch filter {
        case .all: measure == .count ? "Trainings" : measure.label
        default: filter.label
        }
        return "\(subject) · \(period.label)"
    }
}

extension GoalMeasure {
    var label: String {
        if self == .daylight { return "Tageslicht" }
        return trainingMeasure?.label ?? rawValue
    }

    /// "3,5 h", "40 km", "3×"; durations in minutes for a day goal.
    func amount(_ value: Double, period: GoalPeriod) -> String {
        guard let unit = unit(period: period) else { return number(value, period: period) }
        return self == .count ? "\(number(value, period: period))\(unit)" : "\(number(value, period: period)) \(unit)"
    }

    func number(_ value: Double, period: GoalPeriod) -> String {
        switch self {
        case .duration where period == .day: Format.number(value / 60)
        case .duration: Format.number(value / 3600, digits: value < 36_000 ? 1 : 0)
        case .daylight where period == .day: Format.number(value)
        case .daylight: Format.number(value / 60, digits: value < 600 ? 1 : 0)
        case .distance: Format.number(value / 1000, digits: value < 100_000 ? 1 : 0)
        default: Format.number(value)
        }
    }

    func unit(period: GoalPeriod) -> String? {
        switch self {
        case .duration, .daylight: period == .day ? "min" : "h"
        case .distance: "km"
        case .energy: "kcal"
        case .count: "×"
        default: nil
        }
    }
}

extension GoalPeriod {
    var label: String {
        switch self {
        case .day: "Tag"
        case .week: "Woche"
        case .month: "Monat"
        case .year: "Jahr"
        }
    }

    var previousLabel: String {
        switch self {
        case .day: "Gestern"
        case .week: "Vorwoche"
        case .month: "Vormonat"
        case .year: "Vorjahr"
        }
    }
}
