import SwiftUI
import StrainCore

struct TodayView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                dayPicker
                if let dashboard = model.dashboard {
                    rings(dashboard)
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

    private func rings(_ dashboard: Dashboard) -> some View {
        HStack {
            switch dashboard.recovery {
            case let .score(score):
                RingView(progress: score.value / 100, color: .recovery(score.zone), value: "\(Int(score.value.rounded()))%", title: "Recovery")
            case let .calibrating(nights, required):
                RingView(progress: Double(nights) / Double(required), color: .gray, value: "\(nights)/\(required)", title: "Recovery", caption: "Kalibrierung")
            case .noData:
                RingView(progress: 0, color: .gray, value: "–", title: "Recovery", caption: "Keine Nacht")
            }
            RingView(progress: dashboard.strain.strain / StrainScale.maximum, color: .strain, value: Format.strain(dashboard.strain.strain), title: "Strain")
            RingView(progress: (dashboard.sleepPerformance ?? 0) / 100, color: .sleep,
                     value: dashboard.sleepPerformance.map { "\(Int($0.rounded()))%" } ?? "–", title: "Schlaf",
                     caption: dashboard.night.map { Format.duration($0.recovery.sleepDuration) })
        }
    }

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
            Text(dashboard.target.intent.label).font(.subheadline.weight(.semibold))
            Text(dashboard.target.suggestion.text).font(.subheadline).foregroundStyle(.secondary)
            if let band = dashboard.load?.acwrBand {
                Text("ACWR \(dashboard.load!.acwr!.formatted(.number.precision(.fractionLength(2)))) · \(band.label)")
                    .font(.caption).foregroundStyle(Color.acwr(band))
            }
        }
    }

    private func metrics(_ dashboard: Dashboard) -> some View {
        let night = dashboard.night?.recovery
        let score = dashboard.recovery.score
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
