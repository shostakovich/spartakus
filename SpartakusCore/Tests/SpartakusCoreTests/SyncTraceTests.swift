import Foundation
import Testing
@testable import SpartakusCore

@Suite("Sync protocol")
struct SyncTraceTests {
    @Test func phasesThatRunTwiceAreAddedUpInTheirFirstPlace() {
        var trace = SyncTrace(trigger: "health", started: .now, inBackground: true)
        trace.add(phase: "recompute", seconds: 1)
        trace.add(phase: "upload", seconds: 2)
        trace.add(phase: "recompute", seconds: 0.5)

        #expect(trace.phases.map(\.name) == ["recompute", "upload"])
        #expect(trace.phases.first?.seconds == 1.5)
        #expect(trace.slowestPhase?.name == "upload")
    }

    @Test func takesReadingStoringRecordsAndDeletionsFromTheReport() async {
        let store = MockStore()
        let batch = ImportBatch(heartRates: [Fixtures.hr(.appleWatch, "h1", "2026-11-20T08:00:00Z", 120)], deleted: [.healthKit(uuid: "a"), .healthKit(uuid: "b")])
        let importer = MockImporter(id: "healthkit", result: .success(ImportResult(batch: batch, anchor: SyncAnchor())))
        let broken = MockImporter(id: "oura", result: .failure(SomeError()))

        let report = await SyncCoordinator(importers: [importer, broken], store: store, timeZone: Fixtures.utc).sync()
        var trace = SyncTrace(trigger: "button", started: .now, inBackground: false)
        trace.add(report)

        #expect(trace.counts["records.healthkit"] == 3)
        #expect(trace.counts["deleted.healthkit"] == 2)
        #expect(trace.phases.map(\.name) == ["read.healthkit", "store.healthkit"])
        #expect(trace.failures == ["oura"])
    }

    @Test func zeroCountsAreLeftOut() {
        var trace = SyncTrace(trigger: "push", started: .now, inBackground: true)
        trace.add(0, to: "packages")
        #expect(trace.counts.isEmpty)
    }

    @Test func logKeepsTheNewestRunsFirstUpToItsCapacity() {
        var log = SyncTraceLog()
        let start = Fixtures.date("2026-11-20T00:00:00Z")
        for minute in 0..<(SyncTraceLog.capacity + 5) {
            log.append(SyncTrace(trigger: "health", started: start.addingTimeInterval(Double(minute) * 60), inBackground: true))
        }

        #expect(log.runs.count == SyncTraceLog.capacity)
        #expect(log.runs.first?.started == start.addingTimeInterval(Double(SyncTraceLog.capacity + 4) * 60))
        #expect(log.runs(since: start.addingTimeInterval(Double(SyncTraceLog.capacity + 2) * 60)).count == 3)
    }

    @Test func logSurvivesEncoding() throws {
        var log = SyncTraceLog()
        var trace = SyncTrace(trigger: "refresh", started: Fixtures.date("2026-11-20T00:00:00Z"), inBackground: true)
        trace.add(phase: "upload", seconds: 3)
        trace.add(12, to: "packages")
        log.append(trace)

        let decoded = try JSONDecoder().decode(SyncTraceLog.self, from: JSONEncoder().encode(log))
        #expect(decoded == log)
    }
}

@Suite("Heart rate resolution")
struct HeartRateResolutionTests {
    @Test func measuresTheSpacingInsideEachTrainingPerSource() {
        let start = Fixtures.date("2026-11-20T08:00:00Z")
        func samples(_ workout: String, _ source: DataSource, every seconds: Double, count: Int, series: Int = 1) -> [HeartRateResolution.Observation] {
            (0..<count).map {
                HeartRateResolution.Observation(workoutID: workout, source: source, bundleID: nil,
                                                timestamp: start.addingTimeInterval(Double($0) * seconds), count: series)
            }
        }
        // Two trainings an hour apart must not count the hour as a gap.
        let watch = samples("w1", .appleWatch, every: 5, count: 10)
            + samples("w2", .appleWatch, every: 5, count: 10).map { var sample = $0; sample.timestamp += 3600; return sample }
        let garmin = samples("g1", .garminViaHealthKit, every: 60, count: 5, series: 12)

        let survey = HeartRateResolution.survey(watch + garmin)

        #expect(survey.map(\.source) == [.appleWatch, .garminViaHealthKit])
        #expect(survey[0].medianSpacing == 5)
        #expect(survey[0].workouts == 2)
        #expect(survey[0].samples == 20)
        #expect(survey[0].seriesSamples == 0)
        #expect(survey[1].medianSpacing == 60)
        #expect(survey[1].seriesSamples == 5)
    }

    @Test func aSourceWithOneSamplePerTrainingHasNoSpacing() {
        let observation = HeartRateResolution.Observation(workoutID: "o1", source: .ouraAPI, bundleID: nil, timestamp: .now)
        #expect(HeartRateResolution.survey([observation]).first?.medianSpacing == nil)
    }
}
