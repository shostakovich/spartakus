import Charts
import SwiftUI
import StrainCore

struct TrainingView: View {
    @Environment(AppModel.self) private var model
    @State private var period: TrainingPeriod = .year
    @State private var measure: TrainingMeasure = .duration
    @State private var filter: TrainingFilter = .all

    var body: some View {
        let comparison = TrainingComparison(trainings: model.trainings, period: period, measure: measure, filter: filter, today: model.today)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Picker("Zeitraum", selection: $period) {
                    ForEach(TrainingPeriod.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)

                Text(title(comparison)).font(.title3.bold())
                measureChips

                if model.trainings.isEmpty {
                    ContentUnavailableView("Noch keine Trainings", systemImage: "figure.run",
                                           description: Text("Trainings erscheinen hier nach dem ersten Import."))
                } else {
                    cumulativeChart(comparison)
                    barChart(comparison)
                    tiles(comparison)
                }

                // Goals (#7) go here, between the comparison and the training load.

                trainingLoadCard
                history(comparison)
            }
            .padding()
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Training")
        .toolbar {
            ToolbarItem { filterMenu }
        }
        .task {
            // Every sync refreshes them; returning from a training must not reload ten years.
            if model.trainings.isEmpty { await model.refreshTrainings() }
        }
    }

    // MARK: Header

    private func title(_ comparison: TrainingComparison) -> String {
        let current = comparison.windows.current.start
        let previous = comparison.windows.previous?.start ?? current
        return switch period {
        case .week: "Diese Woche vs. Vorwoche"
        case .month: "\(Self.monthName(current)) vs. \(Self.monthName(previous))"
        case .year: "\(current.year) vs. \(previous.year)"
        case .allTime: "Seit \(current.year)"
        }
    }

    private static func monthName(_ day: LocalDate) -> String {
        day.date.formatted(.dateTime.month(.wide))
    }

    private var currentLabel: String {
        switch period {
        case .week: "Diese Woche"
        case .month: Self.monthName(model.today)
        case .year: "\(model.today.year)"
        case .allTime: "Gesamt"
        }
    }

    private var filterMenu: some View {
        let options = TrainingFilter.options(for: model.trainings)
        return Menu {
            Picker("Filter", selection: $filter) {
                Text("Alle Sportarten").tag(TrainingFilter.all)
                Section("Kategorien") {
                    ForEach(options.categories, id: \.self) { Text($0.label).tag(TrainingFilter.category($0)) }
                }
                Section("Sportarten") {
                    ForEach(options.sports, id: \.self) { Text($0.label).tag(TrainingFilter.sport($0)) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(filter.label)
                Image(systemName: "chevron.down").font(.caption)
            }
        }
    }

    private var measureChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(TrainingMeasure.allCases, id: \.self) { item in
                    Button { measure = item } label: {
                        Text(item.label)
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(item == measure ? AnyShapeStyle(.background) : AnyShapeStyle(.secondary))
                            .background(item == measure ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Charts

    private func cumulativeChart(_ comparison: TrainingComparison) -> some View {
        let previousLabel = period.previousLabel
        return Card {
            Text("Aufsummiert bis \(Format.date(model.today, year: false))").font(.headline)
            Text(totalText(comparison.total(measure), measure: measure)).font(.subheadline).foregroundStyle(.secondary)
            Chart {
                if let previousLabel {
                    ForEach(Array(comparison.cumulative.previous.enumerated()), id: \.offset) { _, point in
                        LineMark(x: .value("Tag", point.day.date, unit: .day), y: .value(measure.label, measure.chartValue(point.value)),
                                 series: .value("Zeitraum", previousLabel))
                            .foregroundStyle(by: .value("Zeitraum", previousLabel))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                }
                ForEach(comparison.cumulative.current, id: \.day) { point in
                    LineMark(x: .value("Tag", point.day.date, unit: .day), y: .value(measure.label, measure.chartValue(point.value)),
                             series: .value("Zeitraum", currentLabel))
                        .foregroundStyle(by: .value("Zeitraum", currentLabel))
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                }
            }
            .chartForegroundStyleScale(domain: [currentLabel] + [previousLabel].compactMap { $0 }, range: [Color.strain, Color.gray])
            .chartXScale(domain: comparison.windows.current.start.date...comparison.windows.current.end.adding(days: 1).date)
            .frame(height: 200)
        }
    }

    private func barChart(_ comparison: TrainingComparison) -> some View {
        let legend = barLegend(comparison)
        return Card {
            Chart {
                ForEach(comparison.bars) { bar in
                    if let previous = bar.previous, let previousLabel = period.previousLabel {
                        BarMark(x: .value("Einheit", barLabel(bar.index, comparison)), y: .value(measure.label, measure.chartValue(previous)))
                            .foregroundStyle(by: .value("Sportart", previousLabel))
                            .position(by: .value("Zeitraum", "vorher"))
                    }
                    ForEach(bar.segments, id: \.sport) { segment in
                        BarMark(x: .value("Einheit", barLabel(bar.index, comparison)), y: .value(measure.label, measure.chartValue(segment.value)))
                            .foregroundStyle(by: .value("Sportart", Self.sportLabel(segment.sport)))
                            .position(by: .value("Zeitraum", "jetzt"))
                    }
                }
            }
            .chartForegroundStyleScale(domain: legend.map(\.name), range: legend.map(\.color))
            .chartXScale(domain: comparison.bars.map { barLabel($0.index, comparison) })
            .chartXAxis {
                AxisMarks(values: axisLabels(comparison)) { _ in AxisValueLabel() }
            }
            .frame(height: 200)
        }
    }

    private static let sportColors: [Color] = [.strain, .orange, .teal, .purple]

    private static func sportLabel(_ sport: ActivityType?) -> String {
        sport?.label ?? "Sonstige"
    }

    private func barLegend(_ comparison: TrainingComparison) -> [(name: String, color: Color)] {
        var legend = zip(comparison.sports, Self.sportColors).map { (name: $0.label, color: $1) }
        if comparison.bars.contains(where: { $0.segments.contains { $0.sport == nil } }) {
            legend.append((name: Self.sportLabel(nil), color: .pink.opacity(0.6)))
        }
        if let previousLabel = period.previousLabel { legend.append((name: previousLabel, color: .gray.opacity(0.5))) }
        var seen = Set<String>()
        return legend.filter { seen.insert($0.name).inserted }
    }

    private func barLabel(_ index: Int, _ comparison: TrainingComparison) -> String {
        let start = comparison.windows.current.start
        return switch period {
        case .week: start.adding(days: index).date.formatted(.dateTime.weekday(.abbreviated))
        case .month: "\(index + 1)"
        case .year: LocalDate(year: start.year, month: index + 1, day: 1).date.formatted(.dateTime.month(.abbreviated))
        case .allTime: "\(start.year + index)"
        }
    }

    private func axisLabels(_ comparison: TrainingComparison) -> [String] {
        let step = switch period {
        case .week, .year: 1
        case .month: 5
        case .allTime: comparison.bars.count > 10 ? 2 : 1
        }
        return comparison.bars.map(\.index)
            .filter { period == .month ? ($0 == 0 || ($0 + 1) % step == 0) : $0 % step == 0 }
            .map { barLabel($0, comparison) }
    }

    // MARK: Tiles

    private func tiles(_ comparison: TrainingComparison) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            ForEach(TrainingMeasure.allCases, id: \.self) { item in
                let total = comparison.total(item)
                Button { measure = item } label: {
                    MetricTile(title: item.label, value: item.format(total.current), detail: previousText(total, measure: item))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func totalText(_ total: MeasureTotal, measure: TrainingMeasure) -> String {
        [measure.format(total.current), previousText(total, measure: measure)].compactMap { $0 }.joined(separator: " · ")
    }

    private func previousText(_ total: MeasureTotal, measure: TrainingMeasure) -> String? {
        guard let previous = total.previous, let change = total.change, let label = period.previousLabel else { return nil }
        let arrow = switch change {
        case .up: "↑"
        case .down: "↓"
        case .same: "="
        }
        return "\(arrow) \(label) \(measure.format(previous))"
    }

    // MARK: Training load and history

    private var trainingLoadCard: some View {
        NavigationLink(value: TrainingLoadRoute()) {
            Card {
                HStack {
                    Text("Trainingsbelastung").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                Text(loadSummary).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private var loadSummary: String {
        guard let point = model.loadSeries.last else { return "Noch kein Verlauf." }
        var parts = ["Fitness \(Int(point.ctl.rounded()))", "Ermüdung \(Int(point.atl.rounded()))", "Form \(Format.signed(point.tsb, digits: 0))"]
        if let goal = model.weeklyGoal { parts.append("Belastungsziel \(Int(goal.load.rounded())) / \(Int(goal.target.rounded()))") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func history(_ comparison: TrainingComparison) -> some View {
        HStack {
            Text("Verlauf").font(.headline)
            Spacer()
            Text(comparison.trainings.count == 1 ? "1 Training" : "\(comparison.trainings.count) Trainings")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.top, 8)
        ForEach(comparison.trainings) { training in
            NavigationLink(value: WorkoutRoute(clusterID: training.id, day: training.day)) {
                TrainingRow(training: training)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct TrainingRow: View {
    let training: Training

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: training.category.symbol).foregroundStyle(Color.strain).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(training.sport.value.label).font(.subheadline.weight(.semibold))
                Text(training.day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.twoDigits)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(details).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }

    private var details: String {
        [Format.duration(training.duration),
         training.distanceMeters.map { TrainingMeasure.distance.format($0.value) },
         "\(Int(training.effort.rounded()))"]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

extension TrainingPeriod {
    var label: String {
        switch self {
        case .week: "Woche"
        case .month: "Monat"
        case .year: "Jahr"
        case .allTime: "Gesamt"
        }
    }

    /// Nil for all time, which has no previous period.
    var previousLabel: String? {
        switch self {
        case .week: "Vorwoche"
        case .month: "Vormonat"
        case .year: "Vorjahr"
        case .allTime: nil
        }
    }
}

extension TrainingMeasure {
    var label: String {
        switch self {
        case .duration: "Dauer"
        case .effort: "Anstrengung"
        case .energy: "Kalorien"
        case .distance: "Distanz"
        case .count: "Anzahl"
        }
    }

    func format(_ value: Double) -> String {
        switch self {
        case .duration: Format.longDuration(value)
        case .effort, .count: Format.number(value)
        case .energy: "\(Format.number(value)) kcal"
        case .distance: "\(Format.number(value / 1000, digits: value < 100_000 ? 1 : 0)) km"
        }
    }

    /// Hours and kilometres instead of seconds and metres.
    func chartValue(_ value: Double) -> Double {
        switch self {
        case .duration: value / 3600
        case .distance: value / 1000
        case .effort, .energy, .count: value
        }
    }
}

extension TrainingFilter {
    var label: String {
        switch self {
        case .all: "Alle Sportarten"
        case let .category(category): category.label
        case let .sport(sport): sport.label
        }
    }
}

extension Format {
    /// "45 min", "151 h 2 min".
    static func longDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        guard minutes >= 60 else { return "\(minutes) min" }
        let hours = Format.number(Double(minutes / 60)), rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}
