import SwiftUI
import StrainCore

/// Components, weights and baseline of the recovery score plus the last seven nights.
struct RecoveryDetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let dashboard = model.dashboard {
                    header(dashboard)
                    if let score = dashboard.recovery.score {
                        components(score, dashboard)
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

    /// What lifts and what lowers the score, in one sentence.
    private func summary(_ score: RecoveryScore) -> String {
        let parts = rows(score).filter { abs($0.contribution) >= 0.1 }.sorted { abs($0.contribution) > abs($1.contribution) }
        guard !parts.isEmpty else { return "Alles im Bereich deiner Basis." }
        let lifts = parts.filter { $0.contribution > 0 }.map(\.name)
        let lowers = parts.filter { $0.contribution < 0 }.map(\.name)
        var sentences: [String] = []
        if !lifts.isEmpty { sentences.append("\(ListFormatter.localizedString(byJoining: lifts)) über deiner Basis") }
        if !lowers.isEmpty { sentences.append("\(ListFormatter.localizedString(byJoining: lowers)) darunter") }
        return sentences.joined(separator: ", ") + "."
    }

    struct Row: Identifiable {
        let name: String
        let weight: Double
        let value: String
        let basis: String
        let z: Double?
        var id: String { name }
        var contribution: Double { (z ?? 0) * weight }

        var effect: String {
            guard z != nil else { return "fehlt" }
            switch contribution {
            case 0.25...: return "hebt"
            case 0.1..<0.25: return "hebt leicht"
            case -0.1..<0.1: return "kaum"
            case -0.25 ..< -0.1: return "senkt leicht"
            default: return "senkt"
            }
        }
    }

    private func rows(_ score: RecoveryScore) -> [Row] {
        let night = model.dashboard?.night?.recovery
        return [
            Row(name: "HRV", weight: score.weights.hrv, value: night?.hrv.map { "\(Int($0.rounded())) ms" } ?? "–",
                basis: score.hrvBaseline.map { "Basis \(Int($0.rounded())) ms" } ?? "keine Basis", z: score.hrvZ),
            Row(name: "Ruhepuls", weight: score.weights.restingHeartRate, value: night?.lowestHeartRate.map { "\(Int($0.rounded())) bpm" } ?? "–",
                basis: score.restingHeartRateBaseline.map { "Basis \(Int($0.rounded())) bpm" } ?? "keine Basis", z: score.restingHeartRateZ),
            Row(name: "Schlaf", weight: score.weights.sleep, value: night.map { Format.duration($0.sleepDuration) } ?? "–",
                basis: "Bedarf \(Format.hm(score.sleepNeedHours)) h", z: score.sleepZ),
        ]
        .sorted { $0.weight > $1.weight }
    }

    private func components(_ score: RecoveryScore, _ dashboard: Dashboard) -> some View {
        Card {
            HStack {
                Text("Woraus sie besteht").font(.headline)
                Spacer()
                if dashboard.phase?.isBetaBlocker == true && score.weights.restingHeartRate < 0.2 {
                    PhaseLabel(text: "Betablocker")
                } else {
                    Text("Standard").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            ForEach(rows(score)) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(row.name) · \(Int((row.weight * 100).rounded())) %").font(.subheadline.weight(.semibold))
                        Text("\(row.value) · \(row.basis)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(row.effect).font(.caption.weight(.semibold))
                        .foregroundStyle(row.contribution > 0.1 ? Color.green : (row.contribution < -0.1 ? Color.orange : Color.secondary))
                }
                ProgressView(value: row.weight).tint(.recovery(score.zone))
            }
            Text(footnote(score, dashboard)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func footnote(_ score: RecoveryScore, _ dashboard: Dashboard) -> String {
        var parts: [String] = []
        if dashboard.phase?.isBetaBlocker == true && score.weights.restingHeartRate < 0.2 {
            parts.append("Der Ruhepuls ist medikamentös gedeckelt und zählt deshalb wenig.")
        }
        if let deviation = score.temperatureDeviation, score.temperaturePenalty > 0 {
            parts.append("Hauttemperatur \(Format.signed(deviation)) °C – senkt die Recovery.")
        } else {
            parts.append("Hauttemperatur unauffällig.")
        }
        return parts.joined(separator: " ")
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
        let night = dashboard.night?.recovery
        let walking = model.dayVitals[.walkingHeartRate]
        let recovery = model.dayVitals[.heartRateRecovery]
        return VStack(alignment: .leading, spacing: 8) {
            Text("Weitere Werte").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                MetricTile(title: "Erholungspuls", value: recovery?.value.map { "−\(Int($0.rounded())) bpm" } ?? "–",
                           detail: recovery?.value == nil ? "Nach einem Workout" : "1 min nach dem Workout")
                MetricTile(title: "Puls beim Gehen", value: walking?.value.map { "\(Int($0.rounded())) bpm" } ?? "–",
                           detail: walking?.baseline.map { "Basis \(Int($0.rounded())) bpm" })
                MetricTile(title: "Hauttemperatur", value: night?.temperatureDeviation.map { "\(Format.signed($0)) °C" } ?? "–",
                           detail: "Abweichung zur Basis", color: abs(night?.temperatureDeviation ?? 0) > 0.5 ? .red : .primary)
                MetricTile(title: "Aktive Energie", value: model.activeEnergy.map { "\(Int($0.rounded())) kcal" } ?? "–",
                           detail: "TRIMP \(Int(dashboard.strain.trimp.rounded()))")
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
