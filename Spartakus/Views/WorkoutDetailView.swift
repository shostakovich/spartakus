import Charts
import MapKit
import SwiftUI
import SpartakusCore

struct WorkoutDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let route: WorkoutRoute

    @State private var detail: WorkoutDetail?
    @State private var track: WorkoutTrack?
    @State private var loaded = false
    @State private var showMerge = false

    var body: some View {
        ScrollView {
            if let detail {
                VStack(spacing: 12) {
                    lead(detail)
                    tiles(detail)
                    heartRate(detail)
                    if let track { TrackPanel(track: track) }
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
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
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
        if let cluster = detail?.summary.cluster { track = await model.track(of: cluster) }
    }

    /// What the training did, before any number: Beanspruchung first, then where the heart spent the time.
    private func lead(_ detail: WorkoutDetail) -> some View {
        let training = detail.summary.training
        return Panel(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Format.exertion(training.exertion)).heroNumber(34)
                Text("Beanspruchung").font(.headline).foregroundStyle(.secondary)
            }
            Text(zoneSentence(detail)).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// "9:45–11:45 · überwiegend Zone 3 (1:22 h)."
    private func zoneSentence(_ detail: WorkoutDetail) -> String {
        let training = detail.summary.training
        let span = "\(Format.time(training.start))–\(Format.time(training.end))"
        let seconds = detail.summary.exertion.secondsInZone
        guard let main = seconds.filter({ $0.key >= 1 && $0.value > 0 }).max(by: { $0.value < $1.value }) else {
            return detail.heartRate.isEmpty ? "\(span) · ohne Herzfrequenz, Beanspruchung nur geschätzt." : "\(span) · meist unter Zone 1."
        }
        return "\(span) · überwiegend Zone \(main.key) (\(Format.duration(main.value)))."
    }

    private func tiles(_ detail: WorkoutDetail) -> some View {
        let training = detail.summary.training
        return TileGrid {
            MetricTile(title: "Dauer", value: Format.duration(training.duration),
                       detail: training.activeDuration.map { "aktiv laut \($0.source.label)" } ?? "Start bis Ende")
            MetricTile(title: "Ø Herzfrequenz", value: training.averageHeartRate.map { "\(Int($0.rounded())) bpm" } ?? "–",
                       detail: peakText(training))
            if let distance = training.distanceMeters {
                MetricTile(title: "Distanz", value: (distance.value / 1000).formatted(.number.precision(.fractionLength(1))) + " km",
                           detail: distance.source.label)
            }
            if let energy = training.energyKcal {
                MetricTile(title: "Energie", value: "\(Int(energy.value.rounded())) kcal", detail: energy.source.label)
            }
        }
    }

    /// The peak held for ten seconds, which counts for the max heart rate; without a fine source only the highest
    /// value, which doesn't.
    private func peakText(_ training: Training) -> String? {
        if let peak = training.peakHeartRate { return "Spitze \(Int(peak.rounded())) bpm" }
        return training.maxHeartRate.map { "höchster Wert \(Int($0.rounded())) bpm" }
    }

    /// Heart rate over the zones it ran through, and the time in each zone under it: one card, one palette.
    private func heartRate(_ detail: WorkoutDetail) -> some View {
        Panel(spacing: 10) {
            PanelHeader(title: "Herzfrequenz", detail: "Zonen bis \(Int(detail.zones.maxHeartRate.rounded())) bpm")
            if detail.heartRate.isEmpty {
                Text("Keine Herzfrequenzdaten im Workout-Zeitraum.").foregroundStyle(.secondary)
            } else {
                WorkoutHeartRateChart(points: detail.heartRate, zones: detail.zones,
                                      start: detail.summary.training.start, end: detail.summary.training.end)
                let sources = Set(detail.heartRate.map(\.source))
                HStack(spacing: 4) {
                    Text("HF-Quelle:").font(.caption2).foregroundStyle(.secondary)
                    ForEach(sources.sorted { $0.rawValue < $1.rawValue }, id: \.self) { SourceBadge(source: $0) }
                }
            }
            Divider().padding(.vertical, 2)
            zoneRows(detail)
            if !detail.heartRate.isEmpty {
                Text("Aus Zeit und Puls in den Zonen ergibt sich die Anstrengung \(Int(detail.summary.training.effort.rounded())), das ist eine Beanspruchung von \(Format.exertion(detail.summary.training.exertion)).")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func zoneRows(_ detail: WorkoutDetail) -> some View {
        let seconds = detail.summary.exertion.secondsInZone
        let total = max(1, seconds.values.reduce(0, +))
        let below = seconds[0] ?? 0
        return VStack(spacing: 8) {
            ForEach((1...5).reversed(), id: \.self) { zone in
                let range = detail.zones.range(of: zone)
                ZoneRow(title: "Zone \(zone)", range: "\(Int(range.lowerBound.rounded()))–\(Int(range.upperBound.rounded())) bpm",
                        seconds: seconds[zone] ?? 0, total: total, color: .zone(zone))
            }
            if below >= 60 {
                ZoneRow(title: "Darunter", range: "unter \(Int(detail.zones.range(of: 1).lowerBound.rounded())) bpm",
                        seconds: below, total: total, color: .unsure)
            }
        }
    }

    private func sources(_ detail: WorkoutDetail) -> some View {
        let cluster = detail.summary.cluster
        return Panel(spacing: 8) {
            Text(cluster.members.count > 1 ? "Aus \(cluster.members.count) Quellen zusammengeführt" : "Quelle").font(.headline)
            ForEach(cluster.members) { member in
                // At accessibility sizes the member stacks and "Trennen" goes under it.
                let row = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                    : AnyLayout(HStackLayout())
                row {
                    HStack {
                        SourceBadge(source: member.source)
                        if member.ref == cluster.primary.ref {
                            Text("primär").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    VStack(alignment: .leading) {
                        Text(member.sport.label).font(.subheadline)
                        Text("\(Format.time(member.start))–\(Format.time(member.end))").font(.caption).foregroundStyle(.secondary)
                    }
                    if !typeSize.isAccessibilitySize { Spacer() }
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

/// One zone: its name and range, the time as a band on a track, the time in words. An empty zone shows the
/// track only.
private struct ZoneRow: View {
    let title: String
    let range: String
    let seconds: TimeInterval
    let total: TimeInterval
    let color: Color
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // Name, range and time on one line, the band full width under it.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title).font(.subheadline.weight(.semibold))
                            rangeText
                        }
                        Spacer(minLength: 8)
                        time
                    }
                    band
                }
            } else {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.subheadline.weight(.semibold))
                        rangeText
                    }
                    .frame(width: 104, alignment: .leading)
                    band
                    time.frame(width: 60, alignment: .trailing)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(range)")
        .accessibilityValue(seconds > 0 ? Format.duration(seconds) : "keine Zeit")
    }

    private var rangeText: some View {
        Text(range).font(.caption).foregroundStyle(.secondary).monospacedDigit()
    }

    private var time: some View {
        Text(seconds > 0 ? Format.duration(seconds) : "–")
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(seconds > 0 ? Color.primary : Color.secondary)
            .fixedSize()
    }

    private var band: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.fill)
                if seconds > 0 {
                    Capsule().fill(color).frame(width: max(8, proxy.size.width * seconds / total))
                }
            }
        }
        .frame(height: 10)
    }
}

/// The heart rate as ink over the five zones as bands. The scale runs from zone 1 to the max heart rate on every
/// training, so the same zone has the same height everywhere and a calm ride does not look like a storm.
struct WorkoutHeartRateChart: View {
    let points: [HeartRateMinute]
    let zones: HeartRateZones
    let start: Date
    let end: Date

    var body: some View {
        // Every sample of an hour is too many marks; the thinning keeps each peak and dip.
        let drawn = ChartThinning.minMax(points)
        let values = points.map(\.bpm)
        let low = (min(zones.range(of: 1).lowerBound, values.min() ?? .infinity) / 5).rounded(.down) * 5
        let high = (max(zones.maxHeartRate, values.max() ?? 0) / 5).rounded(.up) * 5
        let first = min(start, points.first?.start ?? start)
        let last = max(end, points.last?.start ?? end)
        Chart {
            ForEach(1...5, id: \.self) { zone in
                let range = zones.range(of: zone)
                RectangleMark(xStart: .value("Beginn", first), xEnd: .value("Ende", last),
                              yStart: .value("unten", range.lowerBound), yEnd: .value("oben", range.upperBound))
                    .foregroundStyle(Color.zone(zone).opacity(0.22))
                    .annotation(position: .overlay, alignment: .leading) {
                        Text("Z\(zone)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
                    }
            }
            ForEach(drawn.indices, id: \.self) { index in
                LineMark(x: .value("Zeit", drawn[index].start), y: .value("bpm", drawn[index].bpm))
                    .foregroundStyle(Color.reading)
                    .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
        }
        .chartXScale(domain: first...last)
        .chartYScale(domain: low...high)
        .chartYAxis {
            AxisMarks(position: .trailing, values: (1...5).map { zones.range(of: $0).lowerBound } + [zones.maxHeartRate]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.cardFill)
                AxisValueLabel { Text(value.as(Double.self).map { "\(Int($0.rounded()))" } ?? "") }
            }
        }
        .frame(height: 220)
        .accessibilityElement()
        .accessibilityLabel("Herzfrequenz im Verlauf des Trainings, vor den Zonen 1 bis 5")
        .accessibilityValue("Schnitt \(Int((values.reduce(0, +) / Double(max(1, values.count))).rounded())) bpm, höchstens \(Int((values.max() ?? 0).rounded())) bpm")
    }
}

/// Where the training went: the track as a line on the map, from its first point to its last.
private struct TrackPanel: View {
    let track: WorkoutTrack

    var body: some View {
        let coordinates = track.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        Panel(spacing: 10) {
            PanelHeader(title: "Strecke", detail: climb.map { "\(Int($0.rounded())) m bergauf" })
            Map(initialPosition: .automatic, interactionModes: [.zoom, .pan]) {
                MapPolyline(coordinates: coordinates).stroke(Color.brand, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                if let start = coordinates.first {
                    Annotation("Start", coordinate: start) { Circle().fill(Color.brand).frame(width: 10, height: 10) }
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityLabel("Karte der Strecke")
        }
    }

    /// Metres gained, from altitude changes of more than a metre (smaller ones are noise).
    private var climb: Double? {
        let altitudes = track.points.compactMap(\.altitude)
        guard altitudes.count > 1 else { return nil }
        var total = 0.0, reference = altitudes[0]
        for altitude in altitudes.dropFirst() {
            if altitude - reference > 1 {
                total += altitude - reference
                reference = altitude
            } else if reference - altitude > 1 {
                reference = altitude
            }
        }
        return total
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
