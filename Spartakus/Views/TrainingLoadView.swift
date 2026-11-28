import Charts
import SwiftUI
import StrainCore

struct TrainingLoadView: View {
    @Environment(AppModel.self) private var model
    @State private var range = 42

    private var points: [TrainingLoadPoint] { Array(model.loadSeries.suffix(range)) }
    private var scale: StrainScale { model.settings.metrics.scale }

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
        .navigationTitle("Training")
    }

    private var chart: some View {
        Panel(spacing: 8) {
            Text("Tages-Strain & Fitness").font(.headline)
            Chart {
                ForEach(points, id: \.day) { point in
                    BarMark(x: .value("Tag", point.day.startDate(in: .current), unit: .day),
                            y: .value("Strain", model.dailyStrain[point.day] ?? scale.strain(fromTRIMP: point.trimp)))
                        .foregroundStyle(Color.strain.opacity(0.7))
                }
                ForEach(points, id: \.day) { point in
                    LineMark(x: .value("Tag", point.day.startDate(in: .current), unit: .day),
                             y: .value("Fitness", scale.strain(fromTRIMP: point.ctl)))
                        .foregroundStyle(by: .value("Reihe", "Fitness"))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Tag", point.day.startDate(in: .current), unit: .day),
                             y: .value("Ermüdung", scale.strain(fromTRIMP: point.atl)))
                        .foregroundStyle(by: .value("Reihe", "Ermüdung"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
            .chartForegroundStyleScale(["Fitness": Color.green, "Ermüdung": Color.orange])
            .chartYScale(domain: 0...21)
            .frame(height: 240)
            Text("Fitness und Ermüdung als Strain-Äquivalent eines durchschnittlichen Tages.").font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func loadCards(_ point: TrainingLoadPoint) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            MetricTile(title: "Fitness (CTL)", value: "\(Int(point.ctl.rounded()))", detail: "42-Tage-Schnitt", dot: .green)
            MetricTile(title: "Ermüdung (ATL)", value: "\(Int(point.atl.rounded()))", detail: "7-Tage-Schnitt", dot: .orange)
            MetricTile(title: "Form (TSB)", value: Format.minus(Format.signed(point.tsb, digits: 0)),
                       detail: point.tsb >= 0 ? "Erholt" : "Ermüdet", dot: point.tsb >= -10 ? .green : (point.tsb >= -30 ? .yellow : .red))
        }
    }

    private func acwrCard(_ point: TrainingLoadPoint) -> some View {
        Panel(spacing: 8) {
            HStack {
                Text("Akut/Chronisch (ACWR)").font(.headline)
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
            Text("< 0,8 niedrig · 0,8–1,3 optimal · 1,3–1,5 Vorsicht · > 1,5 hoch").font(.caption2).foregroundStyle(.secondary)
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

    private func weeklyCard(_ goal: WeeklyLoadGoal) -> some View {
        Panel(spacing: 8) {
            HStack {
                Text("Belastungsziel").font(.headline)
                Spacer()
                Text("\(Int(goal.load.rounded())) / \(Int(goal.target.rounded())) TRIMP").font(.subheadline.monospacedDigit())
            }
            ProgressView(value: min(goal.progress, 1)).tint(goal.progress > 1.15 ? .orange : .strain)
            Text("Abgeleitet: 7 × Fitness × \(model.settings.metrics.load.weeklyProgression.formatted()) – progressive Steigerung.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}
