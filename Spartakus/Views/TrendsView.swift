import Charts
import SwiftUI
import SpartakusCore

struct TrendsView: View {
    @Environment(AppModel.self) private var model
    @State private var years: Int? = 1
    @State private var metric: TrendMetric = .restingHeartRate

    private var schedule: MedicationSchedule { model.engine.schedule }
    private var start: LocalDate? { years.map { model.today.adding(days: -365 * $0) } }
    /// The Mac sidebar lists Journal-Einblicke on its own.
    var showsJournalLink = true

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if showsJournalLink { journalLink }
                Picker("Zeitraum", selection: $years) {
                    Text("1 Jahr").tag(Int?.some(1))
                    Text("3 Jahre").tag(Int?.some(3))
                    Text("Alles").tag(Int?.none)
                }
                .pickerStyle(.segmented)

                if let trends = model.trends {
                    restingChart(trends)
                    tiles(trends)
                    comparison(trends)
                } else {
                    ProgressView().padding(.top, 60)
                }
            }
            .padding()
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .onPage()
        .navigationTitle(showsJournalLink ? "Trends" : "Ruhepuls & Phasen")
        // Runs again when a sync changes the data while Trends shows.
        .task(id: model.trendsAreStale) { await model.ensureTrends() }
    }

    private var journalLink: some View {
        NavigationLink(value: JournalInsightsRoute()) {
            HStack(spacing: 12) {
                Image(systemName: "book.pages")
                    .font(.title3)
                    .frame(width: 40, height: 40)
                    .background(Color.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Journal-Einblicke").font(.headline)
                    Text(journalSummary).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(Color.cardFill, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var journalSummary: String {
        guard let insights = model.journalInsights else { return "Welche Tags mit deiner Tagesform zusammenhängen" }
        let clear = insights.impacts[.recovery]?.filter { $0.status == .clear }.count ?? 0
        return "\(insights.journalDays) Journal-Tage · \(clear) eindeutige Zusammenhänge"
    }

    // MARK: Resting HR chart

    private func restingChart(_ trends: TrendSummary) -> some View {
        let firstMonth = start.map { LocalDate(year: $0.year, month: $0.month, day: 1) }
        let months = trends.restingHeartRateByMonth.filter { month in firstMonth.map { month.month >= $0 } ?? true }
        let first = months.first?.month.date ?? model.today.date
        let bands = schedule.segments.compactMap { segment -> (MedicationPhase, Date, Date)? in
            guard let phase = segment.phase else { return nil }
            let lower = max(phase.start.date, first)
            let upper = (segment.end ?? model.today).adding(days: 1).date
            return lower < upper ? (phase, lower, upper) : nil
        }
        let values = months.map(\.median)
        let domain = (values.min() ?? 40) - 4 ... (values.max() ?? 80) + 4
        return Panel(spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ruhepuls").font(.headline)
                    Text("Monatsmedian, bpm").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let last = months.last {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Format.number(last.median, digits: last.median.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1))
                            .font(.title2.bold()).fontDesign(.rounded).monospacedDigit()
                        Text(caption(last, all: trends.restingHeartRateByMonth)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if months.isEmpty {
                Text("Noch keine Nächte mit Ruhepuls.").foregroundStyle(.secondary).frame(height: 160)
            } else {
                Chart {
                    ForEach(months, id: \.month) { month in
                        LineMark(x: .value("Monat", month.month.date, unit: .month), y: .value("Ruhepuls", month.median))
                            .foregroundStyle(Color.reading)
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("Monat", month.month.date, unit: .month), y: .value("Ruhepuls", month.median))
                            .foregroundStyle(Color.reading)
                            .symbolSize(18)
                    }
                }
                // Phases are context, not a verdict: hatched in a neutral grey behind the line.
                .chartBackground { proxy in
                    GeometryReader { geometry in
                        if let anchor = proxy.plotFrame {
                            let plot = geometry[anchor]
                            ForEach(bands, id: \.0.id) { phase, lower, upper in
                                if let x0 = proxy.position(forX: lower), let x1 = proxy.position(forX: upper) {
                                    let left = max(0, x0), right = min(plot.width, x1)
                                    if right > left {
                                        PhaseHatch(strong: phase.kind == .betaBlocker)
                                            .frame(width: right - left, height: plot.height)
                                            .offset(x: plot.minX + left, y: plot.minY)
                                    }
                                }
                            }
                        }
                    }
                }
                .chartYScale(domain: domain)
                .frame(height: 180)
                .accessibilityLabel("Ruhepuls als Monatsmedian")
                if !bands.isEmpty {
                    HStack(spacing: 12) {
                        legend("Betablocker", opacity: 0.18)
                        if bands.contains(where: { $0.0.kind != .betaBlocker }) { legend("Pause / Andere", opacity: 0.07) }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func legend(_ title: String, opacity: Double) -> some View {
        HStack(spacing: 4) {
            PhaseHatch(strong: opacity > 0.1).frame(width: 14, height: 10).clipShape(RoundedRectangle(cornerRadius: 2))
            Text(title)
        }
    }

    private func caption(_ last: MonthlyValue, all: [MonthlyValue]) -> String {
        let month = Format.month(last.month)
        if let phase = schedule.phase(on: last.month.adding(days: 14)) ?? model.currentPhase {
            return "\(month) · Phase „\(phase.kind.label)“"
        }
        let previousYear = LocalDate(year: last.month.year - 1, month: last.month.month, day: 1)
        guard let before = all.first(where: { $0.month == previousYear }) else { return month }
        let delta = Int((last.median - before.median).rounded())
        if delta == 0 { return "\(month) · wie im Vorjahr" }
        return "\(month) · \(abs(delta)) bpm \(delta < 0 ? "unter" : "über") dem Vorjahr"
    }

    // MARK: Tiles

    private func tiles(_ trends: TrendSummary) -> some View {
        let estimateVO2 = model.currentPhase?.isBetaBlocker == true && model.settings.metrics.medication.markVO2MaxAsEstimate
        return TileGrid {
            MetricTile(title: "Puls beim Gehen", value: trends.recent[.walkingHeartRate].map { "\(Format.number($0)) bpm" } ?? "–",
                       detail: "Median der letzten 30 Tage")
            MetricTile(title: "Erholungspuls", value: trends.recent[.heartRateRecovery].map { "−\(Format.number($0)) bpm" } ?? "–",
                       detail: "Median der letzten 30 Tage")
            MetricTile(title: trends.hrvMetric == .sdnn ? "HRV (SDNN)" : "HRV", value: trends.recent[.hrv].map { "\(Format.number($0)) ms" } ?? "–",
                       detail: "Median der letzten 30 Tage")
            MetricTile(title: estimateVO2 ? "VO₂max (Schätzung)" : "VO₂max",
                       value: trends.latestVO2Max.map { Format.number($0.value, digits: 1) } ?? "–",
                       detail: estimateVO2 ? "Unter Betablocker kein Fitnessmaß" : "Fitness-Schätzung der Uhr",
                       isMuted: estimateVO2)
        }
    }

    // MARK: Comparison

    private func comparison(_ trends: TrendSummary) -> some View {
        let groups = trends.comparison.filter { $0.medians[metric] != nil }
        let values = groups.compactMap { $0.medians[metric] }
        let pad = max(1, ((values.max() ?? 0) - (values.min() ?? 0)) * 0.25)
        let scale = ((values.min() ?? 0) - pad)...((values.max() ?? 1) + pad)
        let reference = groups.first(where: \.isReference)?.medians[metric]
        return Panel(spacing: 8) {
            Text(schedule.isEmpty ? "Jahre im Vergleich" : "Phasen im Vergleich").font(.headline)
            Picker("Messgröße", selection: $metric) {
                ForEach(TrendMetric.allCases, id: \.self) { Text($0.chip).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text("Median · \(metric.unit)").font(.caption).foregroundStyle(.secondary)
            if groups.isEmpty {
                Text("Noch keine Werte.").foregroundStyle(.secondary)
            }
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                let value = group.medians[metric]!
                let previous = groups.dropFirst(index + 1).first?.medians[metric]
                ComparisonRow(
                    name: group.name, range: rangeText(group), value: Format.number(value, digits: metric.digits),
                    delta: deltaText(group, value: value, reference: schedule.isEmpty ? previous : reference),
                    color: group.swatchColor, hollow: group.isPause,
                    position: fraction(value, in: scale), referencePosition: (schedule.isEmpty ? nil : reference).map { fraction($0, in: scale) }
                )
                if index < groups.count - 1 { Divider() }
            }
            if !groups.isEmpty {
                HStack {
                    Text("\(Format.number(scale.lowerBound, digits: metric.digits)) \(metric.unit)")
                    Spacer()
                    Text("\(Format.number(scale.upperBound, digits: metric.digits)) \(metric.unit)")
                }
                .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                .accessibilityHidden(true)
            }
            Text(schedule.isEmpty
                 ? "Ohne eingetragene Medikation vergleicht Spartakus Kalenderjahre. Gibt es Phasen, stehen hier die Phasen."
                 : "Eine Zeile je Phase, die neueste oben. Punkt: Median der Phase. Strich: ohne Medikation.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func fraction(_ value: Double, in range: ClosedRange<Double>) -> Double {
        (value - range.lowerBound) / max(0.001, range.upperBound - range.lowerBound)
    }

    private func rangeText(_ group: ComparisonGroup) -> String {
        let nights = group.nights == 1 ? "1 Nacht" : "\(group.nights) Nächte"
        switch group.kind {
        case let .phase(phase):
            return "\(phase.rangeText) · \(nights)"
        case .withoutMedication:
            guard let last = group.last else { return nights }
            return "bis \(last.date.formatted(.dateTime.month(.abbreviated).year())) · \(nights)"
        case .year:
            guard let first = group.first, let last = group.last else { return nights }
            return first.month == 1 && last.month == 12 ? "ganzes Jahr" : "\(Format.month(first)) – \(Format.month(last))"
        }
    }

    private func deltaText(_ group: ComparisonGroup, value: Double, reference: Double?) -> String {
        if group.isReference { return "Bezug" }
        guard let reference else { return schedule.isEmpty ? "erstes Jahr" : "" }
        let delta = value - reference
        let suffix = schedule.isEmpty ? "zum Vorjahr" : "zu ohne"
        if (delta * pow(10, Double(metric.digits))).rounded() == 0 { return "± 0 \(suffix)" }
        return "\(delta > 0 ? "+" : "−")\(Format.number(abs(delta), digits: metric.digits)) \(suffix)"
    }
}

private struct ComparisonRow: View {
    let name: String
    let range: String
    let value: String
    let delta: String
    let color: Color
    let hollow: Bool
    let position: Double
    let referencePosition: Double?

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .strokeBorder(color, lineWidth: hollow ? 2 : 0)
                    .background(Circle().fill(hollow ? Color.clear : color))
                    .frame(width: 12, height: 12)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.subheadline.weight(.semibold))
                    Text(range).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(value).font(.headline).fontDesign(.rounded).monospacedDigit()
                    if !delta.isEmpty { Text(delta).font(.caption).foregroundStyle(.secondary) }
                }
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    // A dotted rule, not a track: the row is a reading, nothing to drag.
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 8))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: 8))
                    }
                    .stroke(Color.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [1, 4]))
                    if let referencePosition {
                        RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.7))
                            .frame(width: 2, height: 16)
                            .offset(x: referencePosition * proxy.size.width - 1)
                    }
                    Circle()
                        .fill(hollow ? Color.cardFill : color)
                        .overlay(Circle().strokeBorder(color, lineWidth: hollow ? 3 : 0))
                        .frame(width: 12, height: 12)
                        .offset(x: position * proxy.size.width - 6)
                }
                .frame(height: 16)
            }
            .frame(height: 16)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

extension ComparisonGroup {
    var name: String {
        switch kind {
        case let .phase(phase): phase.title
        case .withoutMedication: "Ohne Medikation"
        case let .year(year): String(year)
        }
    }

    var isPause: Bool {
        if case let .phase(phase) = kind { return phase.kind == .pause }
        return false
    }

    /// Phases in the neutral medication grey, the reference without medication and plain years in ink.
    var swatchColor: Color {
        switch kind {
        case .phase: .medication
        case .withoutMedication, .year: .reading
        }
    }
}

extension TrendMetric {
    var chip: String {
        switch self {
        case .restingHeartRate: "Ruhepuls"
        case .walkingHeartRate: "Puls Gehen"
        case .heartRateRecovery: "Erholung"
        case .hrv: "HRV"
        }
    }

    var unit: String {
        switch self {
        case .restingHeartRate, .walkingHeartRate: "bpm"
        case .heartRateRecovery: "bpm/min"
        case .hrv: "ms"
        }
    }

    var digits: Int { self == .heartRateRecovery ? 1 : 0 }
}

/// A medication phase behind a chart: a light neutral ground with fine hatching, stronger for a beta blocker.
struct PhaseHatch: View {
    var strong = true

    var body: some View {
        Color.medication.opacity(strong ? 0.08 : 0.04)
            .overlay(Hatch(color: Color.medication.opacity(strong ? 0.45 : 0.25), spacing: 5, lineWidth: 1))
            .clipped()
    }
}
