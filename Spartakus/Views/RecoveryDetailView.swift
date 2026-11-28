import Charts
import SwiftUI
import StrainCore

/// Contributors, HRV status, night vitals and the last seven nights.
struct RecoveryDetailView: View {
    @Environment(AppModel.self) private var model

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
        .navigationTitle("Recovery")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func header(_ dashboard: Dashboard) -> some View {
        HStack(alignment: .center, spacing: 16) {
            switch dashboard.recovery {
            case let .score(score):
                RingView(progress: score.value / 100, color: .recovery(score.zone), value: "\(Int(score.value.rounded()))%", title: "Recovery")
                    .frame(width: 110)
            case let .calibrating(nights, required):
                RingView(progress: Double(nights) / Double(required), color: .gray, value: "\(nights)/\(required)", title: "Recovery", caption: "Kalibrierung")
                    .frame(width: 110)
            case .noData:
                RingView(progress: 0, color: .gray, value: "–", title: "Recovery", caption: "Keine Nacht").frame(width: 110)
            }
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
        guard !costly.isEmpty else { return "Alles im Bereich deiner Basis." }
        return "Abzüge: " + costly.map { "\(Narrative.contributorName($0.contributor)) −\(Int($0.deduction.rounded()))" }.joined(separator: ", ") + "."
    }

    /// Garmin-style: the 7-night mean against the personal band over the last four weeks.
    private func hrvStatus(_ history: [HRVStatus]) -> some View {
        let latest = history.last!
        return Panel {
            HStack(alignment: .firstTextBaseline) {
                Text("HRV-Status").font(.headline)
                Spacer()
                Text(Narrative.hrvStatusName(latest.state)).font(.subheadline.weight(.semibold))
                    .foregroundStyle(latest.state == .balanced ? Color.green : Color.harmText)
            }
            Chart {
                ForEach(history, id: \.day) { status in
                    let date = status.day.startDate(in: .current)
                    AreaMark(x: .value("Tag", date), yStart: .value("Unten", status.lowerMs), yEnd: .value("Oben", status.upperMs))
                        .foregroundStyle(Color.vitalsBand)
                    LineMark(x: .value("Tag", date), y: .value("7 Nächte", status.meanMs))
                        .foregroundStyle(Color.green)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxis { AxisMarks(position: .trailing) }
            .frame(height: 140)
            Text(Narrative.hrvStatusSentence(latest)).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func history(_ dashboard: Dashboard) -> some View {
        Card {
            Text("Letzte 7 Nächte").font(.headline)
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Nacht").gridColumnAlignment(.leading)
                    Text("Rec.")
                    Text("HRV")
                    Text("Puls")
                    Text("Schlaf")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                Divider()
                ForEach(dashboard.recentNights, id: \.day) { entry in
                    GridRow {
                        Text(Format.shortDay(entry.day)).gridColumnAlignment(.leading)
                        recoveryCell(entry.recovery)
                        Text(entry.night?.recovery.hrv.map { "\(Int($0.rounded()))" } ?? "–")
                        Text(entry.night?.recovery.lowestHeartRate.map { "\(Int($0.rounded()))" } ?? "–")
                        Text(entry.night.map { Format.duration($0.recovery.sleepDuration) } ?? "–")
                    }
                    .font(.subheadline.monospacedDigit())
                }
            }
        }
    }

    /// Values that don't feed the score.
    private func moreValues(_ dashboard: Dashboard) -> some View {
        let walking = model.dayVitals[.walkingHeartRate]
        let recovery = model.dayVitals[.heartRateRecovery]
        return VStack(alignment: .leading, spacing: 8) {
            Text("Weitere Werte").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                MetricTile(title: "Erholungspuls", value: recovery?.value.map { "−\(Int($0.rounded())) bpm" } ?? "–",
                           detail: recovery?.value == nil ? "Nach einem Workout" : "1 min nach dem Workout")
                MetricTile(title: "Puls beim Gehen", value: walking?.value.map { "\(Int($0.rounded())) bpm" } ?? "–",
                           detail: walking?.baseline.map { "Basis \(Int($0.rounded())) bpm" })
                MetricTile(title: "Aktive Energie", value: model.activeEnergy.map { "\(Int($0.rounded())) kcal" } ?? "–",
                           detail: dashboard.strain.map { "TRIMP \(Int($0.trimp.rounded()))" })
            }
        }
    }

    @ViewBuilder
    private func recoveryCell(_ recovery: RecoveryResult) -> some View {
        switch recovery {
        case let .score(score): Text("\(Int(score.value.rounded()))").foregroundStyle(Color.recovery(score.zone)).bold()
        case .calibrating: Text("…").foregroundStyle(.secondary)
        case .noData: Text("–").foregroundStyle(.secondary)
        }
    }
}
