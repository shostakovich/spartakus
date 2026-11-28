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
                }

                GoalsSection()

                trainingLoadCard
                history(comparison)
            }
            .padding()
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .onPage()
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
                    TagChip(title: item.label, isOn: item == measure) { measure = item }
                }
            }
        }
    }

    // MARK: Charts

    private func cumulativeChart(_ comparison: TrainingComparison) -> some View {
        let previousLabel = period.previousLabel
        let total = comparison.total(measure)
        return Panel {
            PanelHeader(title: "\(measure.label) bis \(Format.date(model.today, year: false))", detail: nil)
            VStack(alignment: .leading, spacing: 2) {
                Text(measure.format(total.current)).heroNumber(34)
                if let previous = previousText(total, measure: measure) {
                    Text(previous).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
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
            .accessibilityElement()
            .accessibilityLabel("\(measure.label) aufsummiert, \(currentLabel)\(previousLabel.map { " gegen \($0)" } ?? "")")
            .accessibilityValue(measure.format(total.current))
        }
    }

    private func barChart(_ comparison: TrainingComparison) -> some View {
        let legend = barLegend(comparison)
        return Panel {
            PanelHeader(title: barTitle, detail: measure.unitLabel)
            Chart {
                ForEach(comparison.bars) { bar in
                    if let previous = bar.previous, let previousLabel = period.previousLabel {
                        BarMark(x: .value("Einheit", barLabel(bar.index, comparison)), y: .value(measure.label, measure.chartValue(previous)))
                            .foregroundStyle(by: .value("Sportart", previousLabel))
                            .position(by: .value("Zeitraum", "vorher"))
                    }
                    ForEach(bar.segments, id: \.sport) { segment in
                        BarMark(x: .value("Einheit", barLabel(bar.index, comparison)), y: .value(measure.label, measure.chartValue(segment.value)))
                            .foregroundStyle(by: .value("Sportart", sportLabel(segment.sport)))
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
            .accessibilityElement()
            .accessibilityLabel("\(measure.label) \(barTitle.lowercased()), nach Sportart")
            .accessibilityValue(comparison.bars.map { bar in
                "\(barLabel(bar.index, comparison)) \(measure.format(bar.segments.map(\.value).reduce(0, +)))"
            }.joined(separator: ", "))
        }
    }

    private var barTitle: String {
        switch period {
        case .week, .month: "Je Tag"
        case .year: "Je Monat"
        case .allTime: "Je Jahr"
        }
    }

    /// The user's three most frequent sports over all trainings keep their colour on every period and filter;
    /// everything else is "Andere".
    private var colouredSports: [ActivityType] {
        Array(TrainingFilter.options(for: model.trainings).sports.prefix(Color.sportSlots.count))
    }

    private func sportLabel(_ sport: ActivityType?) -> String {
        guard let sport, colouredSports.contains(sport) else { return "Andere" }
        return sport.label
    }

    private func barLegend(_ comparison: TrainingComparison) -> [(name: String, color: Color)] {
        let shown = Set(comparison.bars.flatMap(\.segments).map { sportLabel($0.sport) })
        var legend = zip(colouredSports, Color.sportSlots).map { (name: $0.label, color: $1) }.filter { shown.contains($0.name) }
        if shown.contains("Andere") { legend.append((name: "Andere", color: .sportOther)) }
        if let previousLabel = period.previousLabel { legend.append((name: previousLabel, color: .previousPeriod)) }
        return legend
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

    // MARK: Comparison

    private func previousText(_ total: MeasureTotal, measure: TrainingMeasure) -> String? {
        guard let previous = total.previous, let change = total.change, let label = period.previousLabel else { return nil }
        if previous == 0 { return "\(period.previousPhrase ?? label) nichts" }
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
            Panel {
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

    /// The same numbers as on the Trainingsbelastung page: fitness and fatigue in Strain.
    private var loadSummary: String {
        guard let point = model.loadSeries.last else { return "Noch kein Verlauf." }
        let scale = model.settings.metrics.scale
        let fitness = scale.strain(fromTRIMP: point.ctl), fatigue = scale.strain(fromTRIMP: point.atl)
        var parts = ["Fitness \(Format.strain(fitness))", "Ermüdung \(Format.strain(fatigue))", "Form \(Format.minus(Format.signed(fitness - fatigue)))"]
        if let goal = model.weeklyGoal { parts.append("Belastungsziel \(Int((goal.progress * 100).rounded())) %") }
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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        HStack(spacing: 12) {
            Image(systemName: training.category.symbol).foregroundStyle(Color.strain).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(training.sport.value.label).font(.subheadline.weight(.semibold))
                Text(training.day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.twoDigits)))
                    .font(.caption).foregroundStyle(.secondary)
                // At accessibility sizes duration and distance go under the date instead of squeezing the name.
                if stacked { Text(details).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            }
            Spacer()
            if !stacked { Text(details).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
            VStack(alignment: .trailing, spacing: 0) {
                Text(Format.strain(training.strain)).font(.subheadline.bold()).fontDesign(.rounded).monospacedDigit()
                Text("Strain").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(minWidth: 36, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: Corner.tile, style: .continuous))
        .contentShape(Rectangle())
    }

    private var details: String {
        [Format.duration(training.duration),
         training.distanceMeters.map { TrainingMeasure.distance.format($0.value) }]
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

    /// "im Vorjahr", for a sentence.
    var previousPhrase: String? {
        switch self {
        case .week: "in der Vorwoche"
        case .month: "im Vormonat"
        case .year: "im Vorjahr"
        case .allTime: nil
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

    /// The unit on a chart's axis.
    var unitLabel: String? {
        switch self {
        case .duration: "Stunden"
        case .distance: "km"
        case .energy: "kcal"
        case .effort, .count: nil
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
