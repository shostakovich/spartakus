import SpartakusStore
import SwiftUI
import SpartakusCore

/// The last sync runs on this device: why each started, how long its parts took and what it moved.
struct SyncLogView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            let runs = model.traceLog.runs
            if runs.isEmpty {
                Text("Noch keine Synchronisierung aufgezeichnet.").foregroundStyle(.secondary)
            } else {
                Section {
                    LabeledContent("Läufe in 24 h", value: "\(model.traceLog.runs(since: .now.addingTimeInterval(-86_400)).count)")
                    LabeledContent("davon im Hintergrund", value: "\(model.traceLog.runs(since: .now.addingTimeInterval(-86_400)).filter(\.inBackground).count)")
                } footer: {
                    Text("Die letzten \(SyncTraceLog.capacity) Läufe dieses Geräts. Übersprungene Weckrufe zählen mit, sie kosten fast nichts.")
                }
                Section("Läufe") {
                    ForEach(runs) { run in
                        DisclosureGroup { SyncRunDetail(run: run) } label: { SyncRunRow(run: run) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .groupedOnPage()
        .navigationTitle("Protokoll")
    }
}

private struct SyncRunRow: View {
    let run: SyncTrace

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(SyncLabels.trigger(run.trigger)).font(.subheadline.weight(.semibold))
                if run.inBackground {
                    Text("Hintergrund").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text(run.started.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            }
            Text(summary).font(.caption).foregroundStyle(run.failures.isEmpty ? Color.secondary : Color.harmText)
        }
        .accessibilityElement(children: .combine)
    }

    private var summary: String {
        if run.counts["skipped"] != nil, run.phases.count <= 1 { return "übersprungen" }
        var parts = [SyncLabels.seconds(run.seconds)]
        if let slowest = run.slowestPhase { parts.append("am längsten \(SyncLabels.phase(slowest.name)) \(SyncLabels.seconds(slowest.seconds))") }
        if !run.failures.isEmpty { parts.append("Fehler: \(run.failures.map(Narrative.sourceName).joined(separator: ", "))") }
        return parts.joined(separator: " · ")
    }
}

private struct SyncRunDetail: View {
    let run: SyncTrace

    var body: some View {
        ForEach(run.phases, id: \.name) { phase in
            LabeledContent(SyncLabels.phase(phase.name), value: SyncLabels.seconds(phase.seconds))
        }
        ForEach(run.counts.sorted { $0.key < $1.key }, id: \.key) { key, value in
            LabeledContent(SyncLabels.count(key), value: key == "bytes" ? value.formatted(.byteCount(style: .file)) : "\(value)")
        }
    }
}

/// Measurements read once on demand: how finely each source records heart rate, and what the store holds.
struct SyncMeasurementsView: View {
    @Environment(AppModel.self) private var model
    @State private var resolution: [HeartRateResolution]?
    @State private var statistics: StoreStatistics?
    @State private var isMeasuring = false
    @State private var failure: String?

    var body: some View {
        Form {
            if model.isHealthKitAvailable && model.settings.deviceRole == .source {
                Section {
                    Button(isMeasuring ? "Misst …" : "Herzfrequenz in Trainings messen") { Task { await measureResolution() } }
                        .disabled(isMeasuring)
                    ForEach(resolution ?? []) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                SourceBadge(source: entry.source)
                                Spacer()
                                Text(entry.medianSpacing.map { "alle \(SyncLabels.seconds($0))" } ?? "ein Wert je Training").monospacedDigit()
                            }
                            Text(resolutionDetail(entry)).font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("Auflösung je Quelle")
                } footer: {
                    Text("Liest die Herzfrequenz der letzten 20 Trainings aus Apple Health: wie dicht jede Quelle misst und ob Health Messreihen zusammenfasst.")
                }
            }
            Section {
                Button("Speicher zählen") { Task { await countStore() } }
                if let statistics {
                    ForEach(statistics.rows, id: \.name) { row in
                        LabeledContent(row.name, value: row.count.formatted())
                    }
                    LabeledContent("Größe", value: statistics.bytes.formatted(.byteCount(style: .file)))
                }
            } header: {
                Text("Speicher")
            }
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(Color.harmText)
            }
        }
        .formStyle(.grouped)
        .groupedOnPage()
        .navigationTitle("Messwerte")
    }

    private func resolutionDetail(_ entry: HeartRateResolution) -> String {
        var parts = ["\(entry.workouts) Trainings", "\(entry.samples.formatted()) Werte"]
        if entry.seriesSamples > 0 { parts.append("\(entry.seriesSamples.formatted()) zusammengefasst") }
        if let bundle = entry.bundleID { parts.append(bundle) }
        return parts.joined(separator: " · ")
    }

    private func measureResolution() async {
        isMeasuring = true
        defer { isMeasuring = false }
        do {
            resolution = try await model.heartRateResolution() ?? []
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func countStore() async {
        do {
            statistics = try await model.storeStatistics()
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}

enum SyncLabels {
    static func trigger(_ trigger: String) -> String {
        switch trigger {
        case "start": "App-Start"
        case "active": "App geöffnet"
        case "pull": "Heruntergezogen"
        case "button": "Von Hand"
        case "full": "Komplett neu"
        case "health": "Apple Health"
        case "health.workout": "Apple Health · Workout"
        case "push": "iCloud-Push"
        case "refresh": "Hintergrund-Aktualisierung"
        case "history.task": "Nachtlauf"
        case "history": "Historie"
        default: trigger
        }
    }

    static func phase(_ name: String) -> String {
        if let source = name.split(separator: ".", maxSplits: 1).last, name.hasPrefix("read.") {
            return "Lesen \(Narrative.sourceName(String(source)))"
        }
        if let source = name.split(separator: ".", maxSplits: 1).last, name.hasPrefix("store.") {
            return "Speichern \(Narrative.sourceName(String(source)))"
        }
        return switch name {
        case "prepare": "Vorbereiten"
        case "recompute": "Neu rechnen"
        case "screen": "Anzeige"
        case "upload": "Hochladen"
        case "trends": "Trends"
        case "trainings": "Trainings laden"
        case "journal": "Journal-Analyse"
        case "backfill": "Historie lesen"
        default: name
        }
    }

    static func count(_ key: String) -> String {
        if key.hasPrefix("records.") { return "Datensätze \(Narrative.sourceName(String(key.dropFirst(8))))" }
        if key.hasPrefix("deleted.") { return "Löschungen \(Narrative.sourceName(String(key.dropFirst(8))))" }
        return switch key {
        case "days.recomputed": "Tage neu gerechnet"
        case "packages.built": "Tagespakete gebaut"
        case "packages.uploaded": "Tagespakete hochgeladen"
        case "bytes": "Hochgeladen"
        case "skipped": "Übersprungen"
        case "locked": "iPhone gesperrt"
        case "storeNotReady": "Erster Import steht aus"
        case "upload.deferred": "Hochladen verschoben"
        case "tracks.uploaded": "Strecken hochgeladen"
        case "chunks.nights": "Etappen Nächte"
        case "chunks.trainings": "Etappen Trainings"
        case "chunks.heartRate": "Etappen Herzfrequenz"
        case "days.maxHeartRate": "Tage mit neuer Max-HF"
        default: key
        }
    }

    /// "1 Lauf", "3 Läufe".
    static func runs(_ count: Int) -> String { count == 1 ? "1 Lauf" : "\(count) Läufe" }

    static func seconds(_ value: Double) -> String {
        value < 10 ? "\(value.formatted(.number.precision(.fractionLength(1)))) s" : "\(Int(value.rounded())) s"
    }
}
