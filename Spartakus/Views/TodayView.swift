import SwiftUI
import StrainCore

struct RecoveryRoute: Hashable {
    let day: LocalDate
}

/// A phase being edited in a sheet.
struct PhaseDraft: Identifiable {
    var phase: MedicationPhase
    var isNew: Bool
    /// Opened from the resting HR jump banner: the start date is a suggestion.
    var fromJump = false
    var id: UUID { phase.id }
}

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @State private var phaseDraft: PhaseDraft?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                dayPicker
                if let dashboard = model.dashboard {
                    if let jump = model.visibleJump { jumpBanner(jump) }
                    if case .calibrating = dashboard.recovery, let phase = dashboard.phase { phaseBanner(phase, dashboard) }
                    rings(dashboard)
                    if let notice = dashboard.recovery.score?.notice, model.visibleJump == nil { noticeRow(notice, dashboard) }
                    if case let .calibrating(nights, required) = dashboard.recovery { calibrationCard(nights: nights, required: required, dashboard) }
                    targetCard(dashboard)
                    metrics(dashboard)
                    workouts(dashboard)
                } else {
                    ProgressView().padding(.top, 60)
                }
            }
            .padding()
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Heute")
        .refreshable { await model.sync() }
        .toolbar {
            ToolbarItem {
                if model.isSyncing {
                    ProgressView()
                } else {
                    Button("Synchronisieren", systemImage: "arrow.triangle.2.circlepath") { Task { await model.sync() } }
                }
            }
        }
        .sheet(item: $phaseDraft) { draft in
            NavigationStack { PhaseEditorView(draft: draft) }
        }
    }

    private var dayPicker: some View {
        HStack {
            Button("Vorheriger Tag", systemImage: "chevron.left") { Task { await model.select(day: model.selectedDay.adding(days: -1)) } }
                .labelStyle(.iconOnly)
            Spacer()
            Text(model.selectedDay == model.today ? "Heute" : Format.day(model.selectedDay)).font(.headline)
            Spacer()
            Button("Nächster Tag", systemImage: "chevron.right") { Task { await model.select(day: model.selectedDay.adding(days: 1)) } }
                .labelStyle(.iconOnly)
                .disabled(model.selectedDay >= model.today)
        }
        .buttonStyle(.borderless)
    }

    // MARK: Banners (only on a detected jump and while calibrating)

    private func jumpBanner(_ jump: RestingHeartRateJump) -> some View {
        let lower = jump.delta < 0
        return Card {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "waveform.path.ecg")
                    .font(.title3)
                    .foregroundStyle(Color.medication)
                    .frame(width: 36, height: 36)
                    .background(Color.medication.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(lower ? "Ruhepuls deutlich niedriger" : "Ruhepuls deutlich höher").font(.headline)
                    Text("Seit \(jump.nights) Nächten \(Format.number(abs(jump.delta))) bpm \(lower ? "unter" : "über") deiner Grundlinie (\(Format.number(jump.recent)) statt \(Format.number(jump.baseline))). Hat sich an deiner Medikation etwas geändert?")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Button {
                    phaseDraft = PhaseDraft(phase: suggestedPhase(for: jump), isNew: true, fromJump: true)
                } label: {
                    Text("Phase eintragen").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    model.dismissJump()
                } label: {
                    Text("Nein").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.medication, lineWidth: 2))
    }

    /// A lower resting HR most likely means a beta blocker started; a higher one under a beta blocker a pause.
    private func suggestedPhase(for jump: RestingHeartRateJump) -> MedicationPhase {
        let kind: MedicationKind = jump.delta < 0 ? .betaBlocker : (model.currentPhase?.isBetaBlocker == true ? .pause : .other)
        return MedicationPhase(kind: kind, start: jump.since, maxHeartRateSource: kind == .betaBlocker ? .workouts : .formula)
    }

    private func phaseBanner(_ phase: MedicationPhase, _ dashboard: Dashboard) -> some View {
        let days = phase.start.days(until: dashboard.day) + 1
        let provisional = if case .previousPhase = dashboard.maxHeartRate.origin { "vorläufig " } else { "" }
        return NavigationLink {
            MedicationSettingsView()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "pills").foregroundStyle(Color.medication)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(phase.kind.label) · seit \(days == 1 ? "heute" : "\(days) Tagen")").font(.subheadline.weight(.semibold))
                    Text("Max-HF \(provisional)\(Int(dashboard.maxHeartRate.value.rounded())) · \(dashboard.maxHeartRate.originLabel)").font(.caption)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .padding(12)
            .foregroundStyle(.primary)
            .background(Color.medication.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func calibrationCard(nights: Int, required: Int, _ dashboard: Dashboard) -> some View {
        Card {
            Text(dashboard.phase == nil ? "Grundlinie im Aufbau" : "Neue Grundlinie im Aufbau").font(.headline)
            HStack(spacing: 4) {
                ForEach(0..<required, id: \.self) { index in
                    Capsule().fill(index < nights ? Color.gray : Color.gray.opacity(0.2)).frame(height: 8)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(nights) von \(required) Nächten gesammelt")
            Text(calibrationText(missing: required - nights, phase: dashboard.phase))
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func calibrationText(missing: Int, phase: MedicationPhase?) -> String {
        let nights = missing == 1 ? "1 Nacht" : "\(missing) Nächte"
        guard let phase else { return "Noch \(nights), dann gibt es einen Recovery-Wert." }
        let scope = phase.isBetaBlocker ? "unter Betablocker" : "dieser Phase"
        return "Noch \(nights), dann gibt es wieder einen Recovery-Wert, verglichen nur mit Nächten \(scope)."
    }

    // MARK: Rings

    private func rings(_ dashboard: Dashboard) -> some View {
        let label = dashboard.phase?.isBetaBlocker == true ? "Betablocker" : nil
        let reserved = model.visibleJump != nil
        return HStack(alignment: .top) {
            NavigationLink(value: RecoveryRoute(day: dashboard.day)) {
                switch dashboard.recovery {
                case let .score(score):
                    RingView(progress: score.value / 100, color: .recovery(score.zone).opacity(reserved ? 0.45 : 1), value: "\(Int(score.value.rounded()))%",
                             title: "Recovery", caption: reserved ? "Vorbehalt" : nil, label: label)
                case let .calibrating(nights, required):
                    RingView(progress: Double(nights) / Double(required), color: .gray, value: "\(nights)/\(required)", title: "Recovery",
                             caption: "Kalibrierung", label: label)
                case .noData:
                    RingView(progress: 0, color: .gray, value: "–", title: "Recovery", caption: "Keine Nacht", label: label)
                }
            }
            .buttonStyle(.plain)
            RingView(progress: dashboard.strain.strain / StrainScale.maximum, color: .strain, value: Format.strain(dashboard.strain.strain), title: "Strain")
            RingView(progress: (dashboard.sleepPerformance ?? 0) / 100, color: .sleep,
                     value: dashboard.sleepPerformance.map { "\(Int($0.rounded()))%" } ?? "–", title: "Schlaf",
                     caption: dashboard.night.map { Format.duration($0.recovery.sleepDuration) })
        }
    }

    private func noticeRow(_ notice: RecoveryNotice, _ dashboard: Dashboard) -> some View {
        NavigationLink(value: RecoveryRoute(day: dashboard.day)) {
            HStack(spacing: 10) {
                Image(systemName: notice.symbol).foregroundStyle(Color.sleep)
                Text(notice.text).font(.subheadline).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
    }

    // MARK: Cards

    private func targetCard(_ dashboard: Dashboard) -> some View {
        Card {
            HStack {
                Label("Ziel-Strain", systemImage: "target").font(.headline)
                Spacer()
                Text("\(Format.strain(dashboard.target.range.lowerBound))–\(Format.strain(dashboard.target.range.upperBound))")
                    .font(.title3.bold().monospacedDigit()).foregroundStyle(Color.strain)
            }
            ProgressView(value: min(dashboard.strain.strain, dashboard.target.range.upperBound), total: dashboard.target.range.upperBound)
                .tint(.strain)
            if case .calibrating = dashboard.recovery {
                Text("\(dashboard.target.intent.label), solange kalibriert wird").font(.subheadline.weight(.semibold))
            } else {
                Text(dashboard.target.intent.label).font(.subheadline.weight(.semibold))
            }
            Text(suggestionText(dashboard)).font(.subheadline).foregroundStyle(.secondary)
            if let band = dashboard.load?.acwrBand {
                Text("ACWR \(dashboard.load!.acwr!.formatted(.number.precision(.fractionLength(2)))) · \(band.label)")
                    .font(.caption).foregroundStyle(Color.acwr(band))
            }
            if dashboard.phase?.isBetaBlocker == true {
                Text("Fühlt sich die Einheit härter an, als der Puls sagt: lieber nach Gefühl.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func suggestionText(_ dashboard: Dashboard) -> String {
        guard case let .zoneSession(_, zone) = dashboard.target.suggestion else { return dashboard.target.suggestion.text }
        let range = HeartRateZones(maxHeartRate: dashboard.bounds.max).range(of: zone)
        return "\(dashboard.target.suggestion.text) · \(Int(range.lowerBound.rounded()))–\(Int(range.upperBound.rounded())) bpm"
    }

    private func metrics(_ dashboard: Dashboard) -> some View {
        let night = dashboard.night?.recovery
        let score = dashboard.recovery.score
        let walking = model.dayVitals[.walkingHeartRate]
        let recovery = model.dayVitals[.heartRateRecovery]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            MetricTile(
                title: night?.hrvMetric == .sdnn ? "HRV (SDNN)" : "HRV (rMSSD)",
                value: night?.hrv.map { "\(Int($0.rounded())) ms" } ?? "–",
                detail: score?.hrvBaseline.map { "Basis \(Int($0.rounded())) ms" },
                color: (score?.hrvZ ?? 0) >= 0 ? .green : .orange
            )
            MetricTile(
                title: "Ruhepuls",
                value: night?.lowestHeartRate.map { "\(Int($0.rounded())) bpm" } ?? "–",
                detail: score?.restingHeartRateBaseline.map { "Basis \(Int($0.rounded())) bpm" },
                color: (score?.restingHeartRateZ ?? 0) >= 0 ? .green : .orange
            )
            MetricTile(
                title: "Erholungspuls",
                value: recovery?.value.map { "−\(Int($0.rounded())) bpm" } ?? "–",
                detail: recovery?.value == nil ? "Nach einem Workout" : "1 min nach dem Workout"
            )
            MetricTile(
                title: "Puls beim Gehen",
                value: walking?.value.map { "\(Int($0.rounded())) bpm" } ?? "–",
                detail: walking?.baseline.map { "Basis \(Int($0.rounded())) bpm" }
            )
            MetricTile(
                title: "Hauttemperatur",
                value: night?.temperatureDeviation.map { "\(Format.signed($0)) °C" } ?? "–",
                detail: "Abweichung zur Basis",
                color: abs(night?.temperatureDeviation ?? 0) > 0.5 ? .red : .primary
            )
            MetricTile(
                title: "Aktive Energie",
                value: model.activeEnergy.map { "\(Int($0.rounded())) kcal" } ?? "–",
                detail: "TRIMP \(Int(dashboard.strain.trimp.rounded()))"
            )
        }
    }

    private func workouts(_ dashboard: Dashboard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Workouts").font(.headline)
            if dashboard.workouts.isEmpty {
                Text("Keine Workouts an diesem Tag.").foregroundStyle(.secondary)
            }
            ForEach(dashboard.workouts) { summary in
                NavigationLink(value: WorkoutRoute(clusterID: summary.id, day: dashboard.day)) {
                    WorkoutRow(summary: summary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

extension RecoveryNotice {
    var text: String {
        switch self {
        case let .temperature(deviation): "Gedämpft: Hauttemperatur \(Format.signed(deviation)) °C über der Basis."
        case let .shortSleep(hours): "Etwas gedämpft: \(Format.number(hours, digits: 1)) h weniger Schlaf als dein Bedarf."
        case .lowHRV: "HRV deutlich unter deiner Basis."
        case .highRestingHeartRate: "Ruhepuls deutlich über deiner Basis."
        }
    }

    var symbol: String {
        switch self {
        case .temperature: "thermometer.medium"
        case .shortSleep: "moon"
        case .lowHRV: "waveform.path"
        case .highRestingHeartRate: "heart"
        }
    }
}

struct WorkoutRow: View {
    let summary: WorkoutSummary

    var body: some View {
        let workout = summary.cluster.primary
        Card {
            HStack(alignment: .top) {
                Image(systemName: workout.category.symbol).font(.title2).frame(width: 36).foregroundStyle(Color.strain)
                VStack(alignment: .leading, spacing: 4) {
                    Text(workout.category.label).font(.headline)
                    Text("\(Format.time(summary.cluster.start)) · \(Format.duration(summary.cluster.duration))").font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        ForEach(summary.cluster.sources, id: \.self) { SourceBadge(source: $0) }
                    }
                    if summary.cluster.members.count > 1 {
                        Text("Aus \(summary.cluster.members.count) Quellen zusammengeführt").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text(Format.strain(summary.strain.strain)).font(.title3.bold().monospacedDigit()).foregroundStyle(Color.strain)
                    Text("Strain").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}
