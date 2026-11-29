import Charts
import SwiftUI
import SpartakusCore

/// Contributors, HRV status, night vitals and the last seven nights.
struct RecoveryDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let dashboard = model.dashboard {
                    header(dashboard)
                    if let score = dashboard.recovery.score {
                        RecoveryContributorsCard(score: score, day: dashboard.day)
                        if score.isRestingHeartRateReduced {
                            Text("Der Ruhepuls ist medikamentös gedeckelt und zählt deshalb nur ein Drittel.")
                                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !dashboard.hrvStatusHistory.isEmpty { hrvStatus(dashboard.hrvStatusHistory) }
                        NightVitalsCard(vitals: score.vitals, night: dashboard.night?.recovery)
                    }
                    history(dashboard)
                    moreValues(dashboard)
                } else {
                    ProgressView().padding(.top, 60)
                }
            }
            .padding()
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .onPage()
        .navigationTitle("Tagesform")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func header(_ dashboard: Dashboard) -> some View {
        // At accessibility sizes the words go under the ring instead of into a narrow column beside it.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        return layout {
            RecoveryRing(recovery: dashboard.recovery).accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 6) {
                Text(headline(dashboard.recovery)).font(.title3.bold())
                if let score = dashboard.recovery.score { Text(summary(score)).font(.subheadline).foregroundStyle(.secondary) }
                comparisonLine(dashboard)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func comparisonLine(_ dashboard: Dashboard) -> some View {
        let nights: Int? = switch dashboard.recovery {
        case let .score(score): score.baselineNights
        case let .calibrating(nights, _): nights
        case .noData: nil
        }
        if let nights {
            if let phase = dashboard.phase {
                NavigationLink {
                    MedicationSettingsView()
                } label: {
                    Text("Verglichen mit \(nights) Nächten \(phase.isBetaBlocker ? "unter Betablocker" : "der Phase „\(phase.kind.label)“") seit \(Format.date(phase.start)).")
                        .font(.caption).multilineTextAlignment(.leading)
                }
            } else {
                Text("Verglichen mit deinen letzten \(nights) Nächten.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func headline(_ recovery: RecoveryResult) -> String {
        switch recovery {
        case let .score(score):
            switch score.zone {
            case .green: "Gut erholt"
            case .yellow: "Mittel erholt"
            case .red: "Wenig erholt"
            }
        case .calibrating: "Grundlinie im Aufbau"
        case .noData: "Keine Nacht"
        }
    }

    /// What costs points, largest first: "Abzüge: Ruhepuls −5, Vortag −1."
    private func summary(_ score: RecoveryScore) -> String {
        let costly = score.byDeduction.filter { $0.deduction >= 1 }.prefix(3)
        guard !costly.isEmpty else { return "Alles nah an deiner Grundlinie." }
        return "Abzüge: " + costly.map { "\(Narrative.contributorName($0.contributor)) −\(Int($0.deduction.rounded()))" }.joined(separator: ", ") + "."
    }

    /// Garmin-style: the 7-night mean against the personal band over the last four weeks.
    private func hrvStatus(_ history: [HRVStatus]) -> some View {
        let latest = history.last!
        return Panel {
            HStack(alignment: .firstTextBaseline) {
                Text("HRV-Status").font(.headline)
                Spacer()
                LegendDot(color: latest.state == .balanced ? .green : .harm, text: Narrative.hrvStatusName(latest.state))
                    .font(.subheadline.weight(.semibold))
            }
            Chart {
                ForEach(history, id: \.day) { status in
                    let date = status.day.startDate(in: .current)
                    AreaMark(x: .value("Tag", date), yStart: .value("Unten", status.lowerMs), yEnd: .value("Oben", status.upperMs))
                        .foregroundStyle(Color.vitalsBand)
                    LineMark(x: .value("Tag", date), y: .value("7 Nächte", status.meanMs))
                        .foregroundStyle(Color.reading)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxis { AxisMarks(position: .trailing) }
            .frame(height: 140)
            .accessibilityElement()
            .accessibilityLabel("HRV, Schnitt über 7 Nächte, gegen deinen Bereich")
            .accessibilityValue("zuletzt \(Int(latest.meanMs.rounded())) ms, Bereich \(Int(latest.lowerMs.rounded())) bis \(Int(latest.upperMs.rounded())) ms")
            Text(Narrative.hrvStatusSentence(latest)).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    /// Tagesform per night as bars in its zone colours, so a bad night stands out without reading; the readings
    /// behind it in a table underneath.
    private func history(_ dashboard: Dashboard) -> some View {
        let nights = dashboard.recentNights.sorted { $0.day < $1.day }
        return Panel(spacing: 8) {
            Text("Letzte 7 Nächte").font(.headline)
            Chart {
                ForEach(nights, id: \.day) { entry in
                    if let score = entry.recovery.score {
                        BarMark(x: .value("Nacht", Format.weekday(entry.day, abbreviated: true)), y: .value("Tagesform", score.value), width: .ratio(0.55))
                            .foregroundStyle(Color.recovery(score.zone))
                            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                            .annotation(position: .top, spacing: 3) {
                                Text("\(Int(score.value.rounded()))").font(.caption.weight(.semibold)).monospacedDigit()
                            }
                    }
                }
            }
            .chartXScale(domain: nights.map { Format.weekday($0.day, abbreviated: true) })
            // Headroom above 100 so the value over the tallest bar never meets the title.
            .chartYScale(domain: 0...118)
            .chartYAxis(.hidden)
            .frame(height: 132)
            .accessibilityElement()
            .accessibilityLabel("Tagesform der letzten 7 Nächte")
            .accessibilityValue(nights.map { entry in
                "\(Format.weekday(entry.day)) \(entry.recovery.score.map { "\(Int($0.value.rounded()))" } ?? "keine")"
            }.joined(separator: ", "))
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Nacht").gridColumnAlignment(.leading)
                    Text("HRV ms")
                    Text("Puls bpm")
                    Text("Schlaf h")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                Divider()
                // Oldest first, like the bars above: a row and its bar share an order.
                ForEach(nights, id: \.day) { entry in
                    GridRow {
                        Text(Format.shortDay(entry.day)).gridColumnAlignment(.leading).lineLimit(1)
                        Text(entry.night?.recovery.hrv.map { "\(Int($0.rounded()))" } ?? "–")
                        Text(entry.night?.recovery.lowestHeartRate.map { "\(Int($0.rounded()))" } ?? "–")
                        Text(entry.night.map { Format.hm($0.recovery.sleepDuration / 3600) } ?? "–")
                    }
                    .font(.subheadline.monospacedDigit())
                }
            }
            .padding(.top, 4)
        }
    }

    /// Values that don't feed the score.
    private func moreValues(_ dashboard: Dashboard) -> some View {
        let walking = model.dayVitals[.walkingHeartRate]
        let recovery = model.dayVitals[.heartRateRecovery]
        return VStack(alignment: .leading, spacing: 8) {
            Text("Weitere Werte").font(.headline)
            TileGrid {
                MetricTile(title: "Erholungspuls", value: recovery?.value.map { "−\(Int($0.rounded())) bpm" } ?? "–",
                           detail: recovery?.value == nil ? "Nach einem Workout" : "1 min nach dem Workout")
                MetricTile(title: "Puls beim Gehen", value: walking?.value.map { "\(Int($0.rounded())) bpm" } ?? "–",
                           detail: walking?.baseline.map { "üblich \(Int($0.rounded())) bpm" })
                MetricTile(title: "Aktive Energie", value: model.activeEnergy.map { "\(Int($0.rounded())) kcal" } ?? "–",
                           detail: dashboard.exertion.map { "Anstrengung \(Int($0.trimp.rounded()))" })
            }
        }
    }
}
