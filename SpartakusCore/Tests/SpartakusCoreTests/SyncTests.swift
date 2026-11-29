import Foundation
import Testing
@testable import SpartakusCore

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

@Suite("Changed days")
struct ChangedDaysTests {
    let window = DateInterval(start: Fixtures.date("2026-11-17T00:00:00Z"), end: Fixtures.date("2026-11-21T00:00:00Z"))

    private func oura(_ batch: ImportBatch) -> ImportBatch {
        var batch = batch
        batch.replacing = RecordKind.allCases.map { ReplaceScope(sources: [.ouraAPI], kind: $0, interval: window) }
        return batch
    }

    private func sync(_ batch: ImportBatch, stored: ImportBatch, deletedDays: Set<LocalDate> = []) async -> SyncReport {
        let store = MockStore()
        store.contents = stored
        store.deletedDays = deletedDays
        let importer = MockImporter(id: "oura", result: .success(ImportResult(batch: batch, anchor: SyncAnchor())))
        return await SyncCoordinator(importers: [importer], store: store, timeZone: Fixtures.utc).sync()
    }

    @Test func aWindowDeliveredAgainUnchangedTouchesNoDay() async {
        let stored = ImportBatch(heartRates: [Fixtures.hr(.ouraAPI, "h1", "2026-11-18T08:00:00Z", 60)],
                                 nights: [Fixtures.night(.ouraAPI, "2026-11-19")])

        let report = await sync(oura(stored), stored: stored)

        #expect(report.affectedDays.isEmpty)
    }

    @Test func onlyTheDayOfAChangedRecordCounts() async {
        let stored = ImportBatch(heartRates: [Fixtures.hr(.ouraAPI, "h1", "2026-11-18T08:00:00Z", 60)],
                                 nights: [Fixtures.night(.ouraAPI, "2026-11-19")])
        var delivered = stored
        delivered.nights = [Fixtures.night(.ouraAPI, "2026-11-19", hrv: 61)]
        delivered.heartRates.append(Fixtures.hr(.ouraAPI, "h2", "2026-11-20T09:00:00Z", 70))

        let report = await sync(oura(delivered), stored: stored)

        #expect(report.affectedDays == [LocalDate(year: 2026, month: 11, day: 19), LocalDate(year: 2026, month: 11, day: 20)])
    }

    @Test func daysOfRecordsTheWindowNoLongerHasComeFromApplying() async {
        let removed = LocalDate(year: 2026, month: 11, day: 17)

        let report = await sync(oura(ImportBatch()), stored: ImportBatch(), deletedDays: [removed])

        #expect(report.affectedDays == [removed])
    }

    @Test func changedVitalsOnlyMarkTheirDayAsVitalDay() async {
        let vital = VitalSample(ref: SourceRef(source: .appleWatch, recordID: "v1"), kind: .vo2Max,
                                date: Fixtures.date("2026-11-18T08:00:00Z"), day: LocalDate(year: 2026, month: 11, day: 18), value: 50)
        var changed = vital
        changed.value = 51

        let same = await sync(ImportBatch(vitals: [vital]), stored: ImportBatch(vitals: [vital]))
        let different = await sync(ImportBatch(vitals: [changed]), stored: ImportBatch(vitals: [vital]))

        #expect(same.vitalDays.isEmpty)
        #expect(different.vitalDays == [LocalDate(year: 2026, month: 11, day: 18)])
        #expect(different.affectedDays.isEmpty)
    }

    @Test func aRecordThatMovesToAnotherDayMarksBothDays() async {
        let stored = Fixtures.night(.ouraAPI, "2026-11-19")
        var moved = stored
        moved.night = LocalDate(year: 2026, month: 11, day: 20)
        moved.sleepEnd = stored.sleepEnd.addingTimeInterval(86_400)
        moved.sleepStart = stored.sleepStart.addingTimeInterval(86_400)

        let report = await sync(oura(ImportBatch(nights: [moved])), stored: ImportBatch(nights: [stored]))

        #expect(report.affectedDays == [LocalDate(year: 2026, month: 11, day: 19), LocalDate(year: 2026, month: 11, day: 20)])
    }

    @Test func comparingReadsOnlyTheStretchesTheBatchCovers() async {
        let store = MockStore()
        let today = Fixtures.hr(.ouraAPI, "a", "2026-11-20T08:00:00Z", 60), yearsAgo = Fixtures.hr(.ouraAPI, "b", "2017-03-01T08:00:00Z", 58)
        let importer = MockImporter(id: "icloud", result: .success(ImportResult(batch: ImportBatch(heartRates: [today, yearsAgo]), anchor: SyncAnchor())))

        _ = await SyncCoordinator(importers: [importer], store: store, timeZone: Fixtures.utc).sync()

        #expect(store.storedIntervals.current.count == 2)
        #expect(store.storedIntervals.current.allSatisfy { $0.duration <= 86_400 })
    }

    @Test func aFirstImportIsTakenAsChangedWithoutComparing() async {
        let start = Fixtures.date("2026-11-18T00:00:00Z")
        let many = (0...SyncCoordinator.comparedRecordLimit).map {
            HeartRateSample(ref: SourceRef(source: .appleWatch, recordID: "h\($0)"), timestamp: start.addingTimeInterval(Double($0) * 4), bpm: 60)
        }
        let store = MockStore()
        let importer = MockImporter(id: "healthkit", result: .success(ImportResult(batch: ImportBatch(heartRates: many), anchor: SyncAnchor())))

        let report = await SyncCoordinator(importers: [importer], store: store, timeZone: Fixtures.utc).sync()

        #expect(store.storedQueries.current.isEmpty)
        #expect(report.affectedDays.contains(LocalDate(year: 2026, month: 11, day: 18)))
    }
}

@Suite("Changed workouts")
struct ChangedWorkoutsTests {
    @Test func aWakeThatBringsNoNewWorkoutCountsNone() async {
        let run = Fixtures.workout(.appleWatch, "w1", "running", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")
        let store = MockStore()
        store.contents = ImportBatch(workouts: [run])
        var edited = run
        edited.energyKcal = 512
        func report(_ workouts: [Workout]) async -> SyncReport {
            let importer = MockImporter(id: "healthkit", result: .success(ImportResult(batch: ImportBatch(workouts: workouts), anchor: SyncAnchor())))
            return await SyncCoordinator(importers: [importer], store: store, timeZone: Fixtures.utc).sync()
        }

        #expect(await report([run]).changedWorkouts == 0)
        #expect(await report([edited]).changedWorkouts == 1)
    }
}
