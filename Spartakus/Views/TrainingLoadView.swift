import Charts
import SwiftUI
import SpartakusCore

struct TrainingLoadView: View {
    @Environment(AppModel.self) private var model
    @State private var range = 42

    private var points: [TrainingLoadPoint] { Array(model.loadSeries.suffix(range)) }
    private let scale = ExertionScale()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("Zeitraum", selection: $range) {
                    Text("4 Wochen").tag(28)
                    Text("6 Wochen").tag(42)
                    Text("3 Monate").tag(90)
                }
                .pickerStyle(.segmented)

                chart
                if let last = model.loadSeries.last {
                    loadCards(last)
                    acwrCard(last)
                }
                if let goal = model.weeklyGoal { weeklyCard(goal) }
            }
            .padding()
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .onPage()
        .navigationTitle("Trainingsbelastung")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var chart: some View {
        Panel(spacing: 8) {
            PanelHeader(title: "Tagesbeanspruchung, Fitness und Ermüdung", detail: nil)
            Chart {
                ForEach(points, id: \.day) { point in
                    BarMark(x: .value("Tag", point.day.startDate(in: .current), unit: .day),
                            y: .value("Beanspruchung", model.dailyExertion[point.day] ?? scale.exertion(fromTRIMP: point.trimp)))
                        .foregroundStyle(Color.exertion.opacity(0.45))
                }
                ForEach(points, id: \.day) { point in
                    LineMark(x: .value("Tag", point.day.startDate(in: .current), unit: .day),
                             y: .value("Fitness", scale.exertion(fromTRIMP: point.ctl)))
                        .foregroundStyle(by: .value("Reihe", "Fitness"))
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Tag", point.day.startDate(in: .current), unit: .day),
                             y: .value("Ermüdung", scale.exertion(fromTRIMP: point.atl)))
                        .foregroundStyle(by: .value("Reihe", "Ermüdung"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [4, 3]))
                }
            }
            .chartForegroundStyleScale(["Fitness": Color.reading, "Ermüdung": Color.secondary])
            .chartYScale(domain: 0...ExertionScale.maximum)
            .frame(height: 240)
            .accessibilityElement()
            .accessibilityLabel("Tagesbeanspruchung als Balken, Fitness und Ermüdung als Linien, alles in Beanspruchung")
            .accessibilityValue(points.last.map { "zuletzt Fitness \(exertion($0.ctl)), Ermüdung \(exertion($0.atl))" } ?? "")
            Text("Fitness und Ermüdung in Beanspruchung: so viel, wie ein üblicher Tag der letzten 6 Wochen bzw. 7 Tage war.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Fitness and fatigue on the chart's scale, so the tiles and the lines say the same number.
    private func exertion(_ trimp: Double) -> String { Format.exertion(scale.exertion(fromTRIMP: trimp)) }

    private func loadCards(_ point: TrainingLoadPoint) -> some View {
        let shape = LoadShape(point)
        return TileGrid {
            MetricTile(title: "Fitness", value: Format.exertion(shape.fitness), detail: "üblicher Tag, 6 Wochen", dot: .reading)
            MetricTile(title: "Ermüdung", value: Format.exertion(shape.fatigue), detail: "üblicher Tag, 7 Tage", dot: .secondary)
            MetricTile(title: "Form", value: shape.formText, detail: "\(shape.form >= 0 ? "erholt" : "ermüdet") · Fitness − Ermüdung")
        }
    }

    private func acwrCard(_ point: TrainingLoadPoint) -> some View {
        Panel(spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Aktivitätsbalance").font(.headline)
                    Text("letzte 7 gegen letzte 28 Tage").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let ratio = point.acwr {
                    Text(ratio.formatted(.number.precision(.fractionLength(2)))).font(.title3.bold()).fontDesign(.rounded).monospacedDigit()
                }
            }
            if let band = point.acwrBand {
                LegendDot(color: .acwr(band), text: band.label).font(.subheadline.weight(.semibold))
                Text(acwrHint(band)).font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("Noch zu wenig Verlauf (mind. 3 Wochen).").foregroundStyle(.secondary)
            }
            Text("unter 0,8 niedrig · 0,8–1,3 optimal · 1,3–1,5 Vorsicht · über 1,5 hoch").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func acwrHint(_ band: ACWRBand) -> String {
        switch band {
        case .low: "Belastung liegt unter deinem Niveau – Raum für mehr."
        case .sweetSpot: "Belastung passt zu deiner Fitness."
        case .caution: "Belastung steigt schnell – Intensität dosieren."
        case .high: "Deutlich mehr als gewohnt – Verletzungsrisiko, Erholung einplanen."
        }
    }

    private var weeklyNote: String {
        let course = model.settings.metrics.course
        let percent = Int((abs(course.factor - 1) * 100).rounded())
        let week = switch course.factor {
        case 1: "Deine übliche Woche"
        case 1...: "Deine übliche Woche plus \(percent) %"
        default: "Deine übliche Woche minus \(percent) %"
        }
        return "\(week), abgeleitet aus deiner Fitness – Kurs: \(course.label)."
    }

    /// The load target as a band, like every other progress in the app.
    private func weeklyCard(_ goal: WeeklyLoadGoal) -> some View {
        Panel(spacing: 8) {
            PanelHeader(title: "Belastungsziel", detail: "diese Woche")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(Int((goal.progress * 100).rounded())) %").font(.title2.bold()).fontDesign(.rounded).monospacedDigit()
                Text("\(Format.number(goal.load)) von \(Format.number(goal.target)) Anstrengung").font(.subheadline).foregroundStyle(.secondary)
            }
            LoadBand(fraction: goal.progress)
            Text(weeklyNote).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Fitness and fatigue of a load point in Beanspruchung, and the form as the difference of the two shown numbers.
struct LoadShape {
    let fitness: Double
    let fatigue: Double

    init(_ point: TrainingLoadPoint) {
        let scale = ExertionScale()
        fitness = scale.exertion(fromTRIMP: point.ctl)
        fatigue = scale.exertion(fromTRIMP: point.atl)
    }

    var form: Double { fitness.rounded(.down) - fatigue.rounded(.down) }
    var formText: String { Format.minus(Format.signed(form, digits: 0)) }
}

/// Progress as the app's striped band; past the end it stays full.
struct LoadBand: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.fill)
                if fraction > 0 {
                    Capsule().fill(Color.exertion)
                        .overlay(BandStripes().padding(.horizontal, 6))
                        .clipShape(Capsule())
                        .frame(width: max(12, proxy.size.width * min(1, fraction)))
                }
            }
        }
        .frame(height: 12)
        .accessibilityElement()
        .accessibilityLabel("\(Int((fraction * 100).rounded())) Prozent")
    }
}
