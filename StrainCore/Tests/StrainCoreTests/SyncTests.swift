import Foundation
import Testing
@testable import StrainCore

@Suite("Sync coordinator")
struct SyncCoordinatorTests {
    let batch = ImportBatch(workouts: [Fixtures.workout(.ouraAPI, "o1", "running", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")])

    @Test func passesStoredAnchorAndSavesNewOne() async {
        let store = MockStore()
        store.anchors.withValue { $0["oura"] = SyncAnchor(lastSync: Fixtures.date("2026-11-19T00:00:00Z")) }
        let newAnchor = SyncAnchor(lastSync: Fixtures.date("2026-11-20T00:00:00Z"))
        let importer = MockImporter(id: "oura", result: .success(ImportResult(batch: batch, anchor: newAnchor)))

        let report = await SyncCoordinator(importers: [importer], store: store, timeZone: Fixtures.utc).sync()

        #expect(importer.receivedAnchors.current == [SyncAnchor(lastSync: Fixtures.date("2026-11-19T00:00:00Z"))])
        #expect(store.anchors.current["oura"] == newAnchor)
        #expect(report.recordCounts["oura"] == 1)
        #expect(report.affectedDays == [LocalDate(year: 2026, month: 11, day: 20)])
    }

    @Test func fullResyncIgnoresAnchors() async {
        let store = MockStore()
        store.anchors.withValue { $0["oura"] = SyncAnchor(lastSync: .now) }
        let importer = MockImporter(id: "oura", result: .success(ImportResult(batch: batch, anchor: SyncAnchor())))

        _ = await SyncCoordinator(importers: [importer], store: store).sync(fullResync: true)

        #expect(importer.receivedAnchors.current == [nil])
    }

    @Test func failingImporterDoesNotBlockOthersOrMoveItsAnchor() async {
        let store = MockStore()
        let broken = MockImporter(id: "healthkit", result: .failure(SomeError()))
        let oura = MockImporter(id: "oura", result: .success(ImportResult(batch: batch, anchor: SyncAnchor(lastSync: .now))))

        let report = await SyncCoordinator(importers: [broken, oura], store: store).sync()

        #expect(report.failures.keys.sorted() == ["healthkit"])
        #expect(store.applied.current.map(\.0) == ["oura"])
        #expect(store.anchors.current["healthkit"] == nil)
    }

    @Test func includesDaysTouchedByDeletions() async {
        let store = MockStore()
        store.deletedDays = [LocalDate(year: 2026, month: 11, day: 2)]
        let importer = MockImporter(id: "hk", result: .success(ImportResult(batch: ImportBatch(deleted: [.healthKit(uuid: "x")]), anchor: SyncAnchor())))

        let report = await SyncCoordinator(importers: [importer], store: store).sync()

        #expect(report.affectedDays == [LocalDate(year: 2026, month: 11, day: 2)])
    }

    @Test func affectedDaysIncludeTheDayOfAWorkoutInItsOwnTimeZone() {
        // 23:30 in Berlin is 07:30 the next morning in Tokyo.
        let batch = ImportBatch(workouts: [Fixtures.workout(.appleWatch, "w", "running", "2026-11-20T22:30:00Z", "2026-11-20T22:50:00Z",
                                                            timeZone: "Asia/Tokyo")])

        let days = batch.affectedDays(in: Fixtures.berlin)

        #expect(days == [LocalDate(year: 2026, month: 11, day: 20), LocalDate(year: 2026, month: 11, day: 21)])
    }
}

@Suite("Garmin importer (phase 2 contract)")
struct GarminImporterTests {
    @Test func mapsActivitiesAndFITHeartRateAsDenseWorkoutSamples() async throws {
        let start = Fixtures.date("2026-11-20T08:00:00Z")
        let importer = GarminImporter(
            client: MockGarminClient(summaries: [GarminActivitySummary(activityId: 42, activityTypeKey: "road_biking", startTimeGMT: start, durationSeconds: 3600)]),
            decoder: MockFITDecoder(records: [FITHeartRateRecord(timestamp: start, bpm: 120), FITHeartRateRecord(timestamp: start.addingTimeInterval(1), bpm: 121)]),
            now: { Fixtures.date("2026-11-21T00:00:00Z") }
        )

        let result = try await importer.importChanges(since: nil)

        #expect(result.batch.workouts.map(\.ref) == [SourceRef(source: .garminAPI, recordID: "42")])
        #expect(result.batch.workouts[0].category == .cycling)
        #expect(result.batch.heartRates.count == 2)
        #expect(result.batch.heartRates.allSatisfy { $0.context == .workout })
    }
}
