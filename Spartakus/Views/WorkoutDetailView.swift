import Charts
import SwiftUI
import StrainCore

struct WorkoutDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let route: WorkoutRoute

    @State private var detail: WorkoutDetail?
    @State private var loaded = false
    @State private var showMerge = false

    var body: some View {
        ScrollView {
            if let detail {
                VStack(spacing: 16) {
                    header(detail)
                    heartRateChart(detail)
                    zones(detail)
                    sources(detail)
                }
                .padding()
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            } else if loaded {
                ContentUnavailableView("Training nicht gefunden", systemImage: "questionmark.circle")
            } else {
                ProgressView().padding(.top, 60)
            }
        }
        .onPage()
        .navigationTitle(detail?.summary.training.sport.value.label ?? "Training")
        .task { await load() }
        .sheet(isPresented: $showMerge) {
            if let detail {
                MergeSheet(cluster: detail.summary.cluster, day: route.day) { dismiss() }
            }
        }
    }

    private func load() async {
        detail = await model.detail(clusterID: route.clusterID, day: route.day)
        loaded = true
    }

    private func header(_ detail: WorkoutDetail) -> some View {
        let training = detail.summary.training
        let span = "\(Format.time(training.start))–\(Format.time(training.end))"
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
            MetricTile(title: "Strain", value: Format.strain(training.strain), detail: "TRIMP \(Int(training.effort.rounded()))", dot: .strain)
            MetricTile(title: "Dauer", value: Format.duration(training.duration),
                       detail: training.activeDuration.map { "\(span) · \($0.source.label)" } ?? span)
            MetricTile(title: "Ø Herzfrequenz", value: training.averageHeartRate.map { "\(Int($0.rounded())) bpm" } ?? "–",
                       detail: training.maxHeartRate.map { "Max \(Int($0.rounded())) bpm" })
            if let distance = training.distanceMeters {
                MetricTile(title: "Distanz", value: (distance.value / 1000).formatted(.number.precision(.fractionLength(1))) + " km",
                           detail: distance.source.label)
            }
            if let energy = training.energyKcal {
                MetricTile(title: "Energie", value: "\(Int(energy.value.rounded())) kcal", detail: energy.source.label)
            }
        }
    }

    private func heartRateChart(_ detail: WorkoutDetail) -> some View {
        Panel(spacing: 8) {
            Text("Herzfrequenz").font(.headline)
            if detail.heartRate.isEmpty {
                Text("Keine Herzfrequenzdaten im Workout-Zeitraum.").foregroundStyle(.secondary)
            } else {
                Chart(detail.heartRate, id: \.start) { minute in
                    LineMark(x: .value("Zeit", minute.start), y: .value("bpm", minute.bpm))
                        .foregroundStyle(Color.red)
                        .interpolationMethod(.monotone)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 200)
                let sources = Set(detail.heartRate.map(\.source))
                HStack(spacing: 4) {
                    Text("HF-Quelle:").font(.caption2).foregroundStyle(.secondary)
                    ForEach(sources.sorted { $0.rawValue < $1.rawValue }, id: \.self) { SourceBadge(source: $0) }
                }
            }
        }
    }

    private func zones(_ detail: WorkoutDetail) -> some View {
        let seconds = detail.summary.strain.secondsInZone
        let total = max(1, seconds.values.reduce(0, +))
        let colors: [Color] = [.gray, .blue, .green, .yellow, .orange, .red]
        return Panel(spacing: 8) {
            Text("Herzfrequenzzonen").font(.headline)
            ForEach((1...5).reversed(), id: \.self) { zone in
                let range = detail.zones.range(of: zone)
                HStack {
                    Text("Zone \(zone)").font(.subheadline.monospacedDigit()).frame(width: 64, alignment: .leading)
                    GeometryReader { geometry in
                        Capsule().fill(colors[zone]).frame(width: max(2, geometry.size.width * (seconds[zone] ?? 0) / total))
                    }
                    .frame(height: 10)
                    Text(Format.duration(seconds[zone] ?? 0)).font(.caption.monospacedDigit()).frame(width: 64, alignment: .trailing)
                }
                .help("\(Int(range.lowerBound))–\(Int(range.upperBound)) bpm")
            }
        }
    }

    private func sources(_ detail: WorkoutDetail) -> some View {
        let cluster = detail.summary.cluster
        return Panel(spacing: 8) {
            Text(cluster.members.count > 1 ? "Aus \(cluster.members.count) Quellen zusammengeführt" : "Quelle").font(.headline)
            ForEach(cluster.members) { member in
                HStack {
                    SourceBadge(source: member.source)
                    if member.ref == cluster.primary.ref {
                        Text("primär").font(.caption2).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading) {
                        Text(member.sport.label).font(.subheadline)
                        Text("\(Format.time(member.start))–\(Format.time(member.end))").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if cluster.members.count > 1 {
                        Button("Trennen") {
                            Task {
                                await model.split(member: member.ref, from: cluster)
                                dismiss()
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            if cluster.isManual {
                Text("Manuell zusammengeführt").font(.caption2).foregroundStyle(.secondary)
            }
            Button("Mit anderem Workout zusammenführen …", systemImage: "arrow.triangle.merge") { showMerge = true }
                .padding(.top, 4)
        }
    }
}

private struct MergeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let cluster: WorkoutCluster
    let day: LocalDate
    let onMerged: () -> Void

    @State private var candidates: [WorkoutCluster] = []

    var body: some View {
        NavigationStack {
            List(candidates) { candidate in
                Button {
                    Task {
                        await model.merge([cluster, candidate])
                        dismiss()
                        onMerged()
                    }
                } label: {
                    HStack {
                        Image(systemName: candidate.primary.category.symbol)
                        VStack(alignment: .leading) {
                            Text(candidate.primary.sport.label)
                            Text("\(Format.time(candidate.start)) · \(Format.duration(candidate.duration))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ForEach(candidate.sources, id: \.self) { SourceBadge(source: $0) }
                    }
                }
            }
            .overlay {
                if candidates.isEmpty { ContentUnavailableView("Keine weiteren Workouts an diesem Tag", systemImage: "figure.walk") }
            }
            .groupedOnPage()
            .navigationTitle("Zusammenführen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
            .task {
                candidates = await model.clusters(on: day).filter { $0.id != cluster.id }
            }
        }
        .frame(minWidth: 360, minHeight: 300)
    }
}
