import Charts
import SwiftUI
import SpartakusCore

struct TrainingView: View {
    @Environment(AppModel.self) private var model
    @State private var period: TrainingPeriod = .year
    @State private var measure: TrainingMeasure = .duration
    @State private var filter: TrainingFilter = .all
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let comparison = TrainingComparison(trainings: model.trainings, period: period, measure: measure, filter: filter,
                                            today: model.today, palette: model.sportPalette)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Picker("Zeitraum", selection: $period) {
                    ForEach(TrainingPeriod.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)

                Text(title(comparison)).font(.title3.bold())

                if model.trainings.isEmpty {
                    ContentUnavailableView("Noch keine Trainings", systemImage: "figure.run",
                                           description: Text("Trainings erscheinen hier nach dem ersten Import."))
                } else {
                    cumulativeChart(comparison)
                    let bars = barSeries(comparison)
                    if bars.columns.count >= 2 { barChart(bars, otherName: otherName(comparison)) }
                }

                GoalsSection()

                TrainingLoadLink()
                if !model.trainings.isEmpty { history(comparison) }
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
        // Categories and sports in submenus of their own: in one flat list "Laufen" the category and "Laufen" the
        // sport would look like the same entry twice, and iOS shows no section titles in this menu.
        return Menu {
            Picker("Filter", selection: $filter) {
                Text("Alle Sportarten").tag(TrainingFilter.all)
            }
            .pickerStyle(.inline)
            Picker(selection: $filter) {
                ForEach(options.categories, id: \.self) { Text($0.label).tag(TrainingFilter.category($0)) }
            } label: {
                Label("Kategorie", systemImage: "square.grid.2x2")
            }
            .pickerStyle(.menu)
            Picker(selection: $filter) {
                ForEach(options.sports, id: \.self) { Text($0.label).tag(TrainingFilter.sport($0)) }
            } label: {
                Label("Sportart", systemImage: "figure.mixed.cardio")
            }
            .pickerStyle(.menu)
        } label: {
            HStack(spacing: 4) {
                Text(filter.label)
                Image(systemName: "chevron.down").font(.caption)
            }
        }
    }

    /// The measure of both charts, chosen in the title of the first one: "Dauer ⌄ bis 28. Nov.".
    private var measureMenu: some View {
        Menu {
            Picker("Messgröße", selection: $measure) {
                ForEach(TrainingMeasure.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(measure.label)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .font(.headline)
            .foregroundStyle(Color.brand)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .padding(.vertical, -10)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Messgröße")
        .accessibilityValue(measure.label)
    }

    private var cumulativeHeader: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 5))
        return layout {
            measureMenu
            Text("bis \(Format.date(model.today, year: false))").font(.headline)
            if !stacked { Spacer(minLength: 0) }
        }
    }

    // MARK: Charts

    private func cumulativeChart(_ comparison: TrainingComparison) -> some View {
        let previousLabel = period.previousLabel
        let total = comparison.total(measure)
        return Panel {
            cumulativeHeader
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
            .chartForegroundStyleScale(domain: [currentLabel] + [previousLabel].compactMap { $0 }, range: [Color.exertion, Color.gray])
            .chartXScale(domain: comparison.windows.current.start.date...comparison.windows.current.end.adding(days: 1).date)
            .chartXAxis {
                if period == .allTime {
                    let axis = Self.allTimeAxis(comparison.windows.current)
                    AxisMarks(values: axis.dates) { _ in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel(format: axis.format)
                    }
                } else {
                    AxisMarks()
                }
            }
            // One line needs no legend; the legend tells this period from the previous one.
            .chartLegend(previousLabel == nil ? .hidden : .automatic)
            .frame(height: 200)
            .accessibilityElement()
            .accessibilityLabel("\(measure.label) aufsummiert, \(currentLabel)\(previousLabel.map { " gegen \($0)" } ?? "")")
            .accessibilityValue(measure.format(total.current))
        }
    }

    private func barChart(_ bars: BarSeries, otherName: String) -> some View {
        let legend = barLegend(bars, otherName: otherName)
        return Panel {
            PanelHeader(title: bars.title, detail: measure.unitLabel)
            Chart {
                ForEach(bars.columns) { column in
                    if let previous = column.previous, let previousLabel = period.previousLabel {
                        BarMark(x: .value("Einheit", column.label), y: .value(measure.label, measure.chartValue(previous)))
                            .foregroundStyle(by: .value("Sportart", previousLabel))
                            .position(by: .value("Zeitraum", "vorher"))
                    }
                    ForEach(column.segments, id: \.sport) { segment in
                        BarMark(x: .value("Einheit", column.label), y: .value(measure.label, measure.chartValue(segment.value)))
                            .foregroundStyle(by: .value("Sportart", segment.sport?.label ?? otherName))
                            .position(by: .value("Zeitraum", "jetzt"))
                    }
                }
            }
            .chartForegroundStyleScale(domain: legend.map(\.name), range: legend.map(\.color))
            // Gesamt with a single sport needs no legend; with a previous period it always explains the grey.
            .chartLegend(period.previousLabel == nil && legend.count < 2 ? .hidden : .automatic)
            .chartXScale(domain: bars.columns.map(\.label))
            .chartXAxis {
                AxisMarks(values: bars.axisLabels) { _ in AxisValueLabel() }
            }
            .frame(height: 200)
            .accessibilityElement()
            .accessibilityLabel("\(measure.label) \(bars.title.lowercased()), nach Sportart")
            .accessibilityValue(bars.columns.map { column in
                "\(column.label) \(measure.format(column.segments.map(\.value).reduce(0, +)))"
            }.joined(separator: ", "))
        }
    }

    /// The bars of the period. Gesamt shows years, and months or days when the trainings cover too little time
    /// for two bars.
    private func barSeries(_ comparison: TrainingComparison) -> BarSeries {
        let start = comparison.windows.current.start
        switch period {
        case .week, .month:
            return BarSeries(title: "Je Tag", columns: columns(comparison), axisLabels: axisLabels(comparison, step: period == .month ? 5 : 1))
        case .year:
            return BarSeries(title: "Je Monat", columns: columns(comparison), axisLabels: axisLabels(comparison, step: 1))
        case .allTime where comparison.bars.count >= 2:
            return BarSeries(title: "Je Jahr", columns: columns(comparison), axisLabels: axisLabels(comparison, step: comparison.bars.count > 10 ? 2 : 1))
        case .allTime:
            let today = model.today
            let months = (today.year - start.year) * 12 + today.month - start.month + 1
            if months >= 2 {
                let first = LocalDate(year: start.year, month: start.month, day: 1)
                let columns = bucketed(comparison, count: months) { (($0.year - first.year) * 12 + $0.month - first.month) } label: {
                    Format.month(first.adding(months: $0))
                }
                return BarSeries(title: "Je Monat", columns: columns, axisLabels: Self.every(months > 6 ? 2 : 1, of: columns))
            }
            let days = start.days(until: today) + 1
            let columns = bucketed(comparison, count: days) { start.days(until: $0) } label: { "\(start.adding(days: $0).day)" }
            return BarSeries(title: "Je Tag", columns: columns, axisLabels: Self.every(5, of: columns))
        }
    }

    private func columns(_ comparison: TrainingComparison) -> [BarColumn] {
        comparison.bars.map { bar in
            BarColumn(id: bar.index, label: barLabel(bar.index, comparison),
                      segments: bar.segments.map { BarColumn.Segment(sport: $0.sport, value: $0.value) }, previous: bar.previous)
        }
    }

    /// Bars of the trainings by a finer unit than the comparison's, stacked like its bars: its sports, then the rest.
    private func bucketed(
        _ comparison: TrainingComparison, count: Int, index: (LocalDate) -> Int, label: (Int) -> String
    ) -> [BarColumn] {
        let sports = comparison.sports
        let byBucket = Dictionary(grouping: comparison.trainings) { index($0.day) }
        return (0..<count).map { bucket in
            let bySport = Dictionary(grouping: byBucket[bucket] ?? []) { sports.contains($0.sport.value) ? $0.sport.value : nil }
                .mapValues { $0.reduce(0) { $0 + measure.value(of: $1) } }
            let segments = (sports.map(Optional.some) + [nil]).compactMap { sport -> BarColumn.Segment? in
                guard let value = bySport[sport], value > 0 else { return nil }
                return BarColumn.Segment(sport: sport, value: value)
            }
            return BarColumn(id: bucket, label: label(bucket), segments: segments, previous: nil)
        }
    }

    /// The stack of sports outside the palette: named when it is one sport (a filter to it, say), else "Andere".
    private func otherName(_ comparison: TrainingComparison) -> String {
        comparison.otherSports.count == 1 ? comparison.otherSports[0].label : "Andere"
    }

    /// The palette's sports in slot order, then the rest, then the previous period: the colours come from
    /// `model.sportPalette`, the same as the icons in the history and on Heute.
    private func barLegend(_ bars: BarSeries, otherName: String) -> [(name: String, color: Color)] {
        let segments = bars.columns.flatMap(\.segments)
        var legend = model.sportPalette.sports.filter { sport in segments.contains { $0.sport == sport } }
            .map { (name: $0.label, color: Color.sport($0, in: model.sportPalette)) }
        if segments.contains(where: { $0.sport == nil }) { legend.append((name: otherName, color: .sportOther)) }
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

    private func axisLabels(_ comparison: TrainingComparison, step: Int) -> [String] {
        comparison.bars.map(\.index)
            .filter { period == .month ? ($0 == 0 || ($0 + 1) % step == 0) : $0 % step == 0 }
            .map { barLabel($0, comparison) }
    }

    private static func every(_ step: Int, of columns: [BarColumn]) -> [String] {
        columns.filter { $0.id % step == 0 }.map(\.label)
    }

    /// Gesamt runs from the first training to today: a label at the start of every month or year, few enough
    /// that none is cut off on a phone.
    private static func allTimeAxis(_ window: PeriodWindow) -> (dates: [Date], format: Date.FormatStyle) {
        let (dates, format) = allTimeMarks(window)
        // A label starts at its mark; one in the last tenth of the axis would run out of the chart.
        let last = window.start.date.addingTimeInterval(window.end.adding(days: 1).date.timeIntervalSince(window.start.date) * 0.9)
        return (dates.filter { $0 <= last }, format)
    }

    private static func allTimeMarks(_ window: PeriodWindow) -> (dates: [Date], format: Date.FormatStyle) {
        let start = window.start, end = window.end
        let months = (end.year - start.year) * 12 + end.month - start.month
        func spaced<T>(_ items: [T], most: Int = 4) -> [T] {
            let step = max(1, Int((Double(items.count) / Double(most)).rounded(.up)))
            return items.enumerated().filter { $0.offset % step == 0 }.map(\.element)
        }
        if months > 24 {
            let years = (start.year + 1...end.year).map { LocalDate(year: $0, month: 1, day: 1).date }
            return (spaced(years, most: 5), .dateTime.year())
        }
        if months >= 2 {
            let first = LocalDate(year: start.year, month: start.month, day: 1)
            let firsts = (1...months).map { first.adding(months: $0).date }
            let format: Date.FormatStyle = start.year == end.year ? .dateTime.month(.abbreviated) : .dateTime.month(.abbreviated).year(.twoDigits)
            return (spaced(firsts), format)
        }
        let days = start.days(until: end)
        let step = max(7, Int((Double(days) / 4).rounded(.up)))
        return (stride(from: 0, through: days, by: step).map { start.adding(days: $0).date }, .dateTime.day().month(.defaultDigits))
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

    /// The trainings of the period as one grouped card, newest first.
    private func history(_ comparison: TrainingComparison) -> some View {
        let count = comparison.trainings.count
        return Panel(spacing: 0, padding: 0) {
            PanelHeader(title: "Verlauf", detail: count == 0 ? nil : count == 1 ? "1 Training" : "\(count) Trainings")
                .padding([.horizontal, .top], 16)
                .padding(.bottom, count == 0 ? 4 : 8)
            if count == 0 {
                Text("Keine Trainings in diesem Zeitraum.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding([.horizontal, .bottom], 16)
            } else {
                // Names the column of numbers once; the word is too long to repeat in every row.
                Text("Beanspruchung").font(.caption2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 16)
                    .accessibilityHidden(true)
            }
            LazyVStack(spacing: 0) {
                ForEach(Array(comparison.trainings.enumerated()), id: \.element.id) { offset, training in
                    NavigationLink(value: WorkoutRoute(clusterID: training.id, day: training.day)) {
                        TrainingRow(training: training, colour: .sport(training.sport.value, in: model.sportPalette), separated: offset > 0)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, count == 0 ? 0 : 4)
        }
    }
}

/// A column of the bar chart: one day, month or year.
private struct BarColumn: Identifiable {
    /// Part of a bar; `sport` nil stands for all sports outside the comparison's stacked ones.
    struct Segment {
        let sport: ActivityType?
        let value: Double
    }

    let id: Int
    let label: String
    let segments: [Segment]
    /// The same unit of the previous period; nil for Gesamt.
    let previous: Double?
}

private struct BarSeries {
    let title: String
    let columns: [BarColumn]
    let axisLabels: [String]
}

private struct TrainingRow: View {
    let training: Training
    /// The sport's colour in the bars above.
    let colour: Color
    /// A line above the row, from the name on, as in a grouped list.
    var separated = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        HStack(spacing: 12) {
            // The icon stops growing at the largest standard size, so the name keeps the width at accessibility sizes.
            Image(systemName: training.category.symbol).foregroundStyle(colour)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(training.sport.value.label).font(.subheadline.weight(.semibold))
                Text(training.day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.twoDigits)))
                    .font(.caption).foregroundStyle(.secondary)
                // At accessibility sizes duration and distance go under the date instead of squeezing the name.
                if stacked { Text(details).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            }
            Spacer()
            if !stacked { Text(details).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
            Text(Format.exertion(training.exertion)).font(.subheadline.bold()).fontDesign(.rounded).monospacedDigit()
                .frame(minWidth: 36, alignment: .trailing)
                .accessibilityLabel("Beanspruchung \(Format.exertion(training.exertion))")
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .overlay(alignment: .top) {
            if separated { Divider().padding(.leading, 16 + 28 + 12) }
        }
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
        // A no-break space keeps number and unit on one line.
        case .distance: "\(Format.number(value / 1000, digits: value < 100_000 ? 1 : 0))\u{00A0}km"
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

/// The way to Trainingsbelastung, with its numbers in Beanspruchung: in Training and behind the Beanspruchung ring.
struct TrainingLoadLink: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationLink(value: TrainingLoadRoute()) {
            Panel {
                HStack {
                    Text("Trainingsbelastung").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                Text(summary).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    /// The same numbers as on the Trainingsbelastung page: fitness and fatigue in Beanspruchung.
    private var summary: String {
        guard let point = model.loadSeries.last else { return "Noch kein Verlauf." }
        let shape = LoadShape(point)
        var parts = ["Fitness \(Format.exertion(shape.fitness))", "Ermüdung \(Format.exertion(shape.fatigue))", "Form \(shape.formText)"]
        if let goal = model.weeklyGoal { parts.append("Belastungsziel \(Int((goal.progress * 100).rounded())) %") }
        return parts.joined(separator: " · ")
    }
}
