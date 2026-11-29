import Foundation
import GRDB
import Testing
import SpartakusCore
@testable import SpartakusStore

private let utc = TimeZone(identifier: "UTC")!
private let berlin = TimeZone(identifier: "Europe/Berlin")!

private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

private func sample(_ source: DataSource, _ iso: String, _ bpm: Double, _ context: HeartRateContext = .allDay) -> HeartRateSample {
    HeartRateSample(seriesSource: source, bundleID: "com.example", timestamp: date(iso), bpm: bpm, context: context)
}

private func workout(_ id: String, _ start: String, minutes: Double = 30) -> Workout {
    Workout(ref: SourceRef(source: .appleWatch, recordID: id), activityName: "Laufen", start: date(start), end: date(start).addingTimeInterval(minutes * 60))
}

/// Hands a fixed batch to the sync.
private struct FixedImporter: SourceImporter {
    let id: String
    let batch: ImportBatch
    func importChanges(since anchor: SyncAnchor?) async throws -> ImportResult { ImportResult(batch: batch, anchor: SyncAnchor(lastSync: .now)) }
}

@Suite("Local store")
struct LocalStoreTests {
    @Test func storesRecordsAndHeartRateAndReadsThemBack() async throws {
        let store = try LocalStore.inMemory(timeZone: utc)
        let run = workout("w1", "2026-11-20T08:00:00Z")
        let heartRates = [sample(.appleWatch, "2026-11-20T08:00:05Z", 120, .workout), sample(.appleWatch, "2026-11-20T08:00:10Z", 125, .workout),
                          sample(.ouraAPI, "2026-11-20T03:00:00Z", 50, .rest)]
        let night = NightlyRecovery(ref: SourceRef(source: .ouraAPI, recordID: "n1"), night: LocalDate(year: 2026, month: 11, day: 20),
                                    sleepStart: date("2026-11-19T23:00:00Z"), sleepEnd: date("2026-11-20T07:00:00Z"), sleepDuration: 7 * 3600)

        _ = try await store.apply(ImportBatch(workouts: [run], heartRates: heartRates, nights: [night]), anchor: SyncAnchor(lastSync: date("2026-11-20T09:00:00Z")), importerID: "x")

        let day = DateInterval(start: date("2026-11-20T00:00:00Z"), duration: 86_400)
        #expect(try await store.workouts(in: day) == [run])
        #expect(Set(try await store.heartRates(in: day)) == Set(heartRates))
        #expect(try await store.allNights() == [night])
        #expect(try await store.anchor(for: "x")?.lastSync == date("2026-11-20T09:00:00Z"))
        #expect(try await store.firstAllDayHeartRate(of: .ouraAPI) == date("2026-11-20T03:00:00Z"))
        #expect(try await store.firstAllDayHeartRate(of: .appleWatch) == nil)
    }

    @Test func aWindowDeliveredAgainChangesNoDay() async throws {
        let store = try LocalStore.inMemory(timeZone: utc)
        let window = DateInterval(start: date("2026-11-18T00:00:00Z"), end: date("2026-11-21T00:00:00Z"))
        var batch = ImportBatch(heartRates: [sample(.ouraAPI, "2026-11-19T08:00:00Z", 60), sample(.ouraAPI, "2026-11-20T08:00:00Z", 61)])
        batch.replacing = RecordKind.allCases.map { ReplaceScope(sources: [.ouraAPI], kind: $0, interval: window) }
        let coordinator = SyncCoordinator(importers: [FixedImporter(id: "oura", batch: batch)], store: store, timeZone: utc)

        let first = await coordinator.sync()
        let again = await coordinator.sync()

        #expect(first.affectedDays.count == 2)
        #expect(again.affectedDays.isEmpty)
    }

    @Test func aFileThatIsNoDatabaseCountsAsDamaged() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 7, count: 4096).write(to: url)

        #expect(throws: (any Error).self) { try LocalStore.open(at: url) }
        do { _ = try LocalStore.open(at: url) } catch { #expect(LocalStore.isDamaged(error)) }
        #expect(!LocalStore.isDamaged(CocoaError(.fileReadNoPermission)))
    }

    @Test func dataDaysStartWithTheOldestRecordAPackageReads() async throws {
        let store = try LocalStore.inMemory(timeZone: utc)
        let old = LocalDate(year: 2020, month: 3, day: 1)
        _ = try await store.apply(ImportBatch(workouts: [workout("w1", "2026-11-20T08:00:00Z")],
                                              activities: [DailyActivity(ref: SourceRef(source: .ouraAPI, recordID: "a1"), day: old, activeEnergyKcal: 300)]),
                                  anchor: SyncAnchor(), importerID: "x")

        #expect(try await store.dataDays()?.lowerBound == old)
    }

    @Test func removingAnActivityTouchesItsDay() async throws {
        let store = try LocalStore.inMemory(timeZone: utc)
        let day = LocalDate(year: 2026, month: 11, day: 20)
        let activity = DailyActivity(ref: SourceRef(source: .ouraAPI, recordID: "a1"), day: day, activeEnergyKcal: 300)
        _ = try await store.apply(ImportBatch(activities: [activity]), anchor: SyncAnchor(), importerID: "x")

        let touched = try await store.apply(ImportBatch(replacing: [ReplaceScope(sources: [.ouraAPI], kind: .activity,
                                                                                 interval: day.interval(in: utc))]),
                                            anchor: SyncAnchor(), importerID: "x")

        #expect(touched == [day])
    }

    @Test func deletingASourceNamesEveryDayItHadDataOn() async throws {
        let store = try LocalStore.inMemory(timeZone: utc)
        let night = NightlyRecovery(ref: SourceRef(source: .ouraAPI, recordID: "n1"), night: LocalDate(year: 2026, month: 11, day: 18),
                                    sleepStart: date("2026-11-17T23:00:00Z"), sleepEnd: date("2026-11-18T07:00:00Z"), sleepDuration: 8 * 3600)
        _ = try await store.apply(ImportBatch(heartRates: [sample(.ouraAPI, "2026-11-20T08:00:00Z", 60), sample(.appleWatch, "2026-11-21T08:00:00Z", 70)],
                                              nights: [night]), anchor: SyncAnchor(), importerID: "x")

        let days = try await store.deleteAll(of: .ouraAPI)

        #expect(days == [LocalDate(year: 2026, month: 11, day: 18), LocalDate(year: 2026, month: 11, day: 20)])
    }

    @Test func findsStoredRecordsByKeyWhereverTheyLie() async throws {
        let store = try LocalStore.inMemory(timeZone: utc)
        let old = workout("w1", "2016-03-01T08:00:00Z"), recent = workout("w2", "2026-11-20T08:00:00Z")
        _ = try await store.apply(ImportBatch(workouts: [old, recent, workout("w3", "2026-11-21T08:00:00Z")]), anchor: SyncAnchor(), importerID: "x")

        let found = try await store.stored(.workout, keys: [old.ref, recent.ref, SourceRef(source: .appleWatch, recordID: "missing")])

        #expect(Set(found.workouts) == [old, recent])
    }

    @Test func aReplacedWindowDropsWhatTheSourceNoLongerHasAndReportsItsDays() async throws {
        let store = try LocalStore.inMemory(timeZone: utc)
        let window = DateInterval(start: date("2026-11-18T00:00:00Z"), end: date("2026-11-21T00:00:00Z"))
        let kept = sample(.ouraAPI, "2026-11-20T08:00:00Z", 61)
        _ = try await store.apply(ImportBatch(heartRates: [sample(.ouraAPI, "2026-11-19T08:00:00Z", 60), kept, sample(.appleWatch, "2026-11-19T08:00:00Z", 70)]),
                                  anchor: SyncAnchor(), importerID: "x")

        let touched = try await store.apply(ImportBatch(heartRates: [kept], replacing: [ReplaceScope(sources: [.ouraAPI], kind: .heartRate, interval: window)]),
                                            anchor: SyncAnchor(), importerID: "x")

        #expect(touched == [LocalDate(year: 2026, month: 11, day: 19)])
        #expect(Set(try await store.heartRates(in: window)) == [kept, sample(.appleWatch, "2026-11-19T08:00:00Z", 70)])
    }

    @Test func deletesARecordByItsHealthKitID() async throws {
        let store = try LocalStore.inMemory(timeZone: utc)
        let run = workout("uuid-1", "2026-11-20T08:00:00Z")
        _ = try await store.apply(ImportBatch(workouts: [run]), anchor: SyncAnchor(), importerID: "x")

        let touched = try await store.apply(ImportBatch(deleted: [.healthKit(uuid: "uuid-1")]), anchor: SyncAnchor(), importerID: "x")

        #expect(touched == [LocalDate(year: 2026, month: 11, day: 20)])
        #expect(try await store.workouts(in: DateInterval(start: date("2026-11-20T00:00:00Z"), duration: 86_400)).isEmpty)
    }

    @Test func mergesJournalGoalsAndOverridesWithoutLosingAnything() async throws {
        let store = try LocalStore.inMemory(timeZone: utc)
        let day = LocalDate(year: 2026, month: 11, day: 20)
        let entry = JournalEntry(day: day, tags: ["alcohol"], confirmed: true, modifiedAt: date("2026-11-20T20:00:00Z"))
        let override = LoggedOverride(id: "o1", createdAt: date("2026-11-20T20:00:00Z"), override: .merge([SourceRef(source: .appleWatch, recordID: "a")]))

        _ = try await store.merge(journal: Journal(entries: [entry]))
        let merged = try await store.merge(journal: Journal())
        #expect(merged.entry(on: day) == entry)
        #expect(try await store.mergeOverrides([override]))
        #expect(try await store.mergeOverrides([override]) == false)
        #expect(try await store.loggedOverrides() == [override])
    }

    @Test func demoDataGivesTheSameLoadsAsTheRecomputerOnItsOwn() async throws {
        let now = date("2026-11-28T11:30:00Z")
        let demo = DemoData(now: now, timeZone: berlin)
        let engine = MetricsEngine(settings: demo.settings, timeZone: berlin)
        let store = try LocalStore.inMemory(timeZone: berlin)
        _ = try await store.apply(demo.batch, anchor: SyncAnchor(), importerID: "demo")
        let today = LocalDate(now, in: berlin)
        let first = try #require(try await store.earliestDataDay())

        let moved = try await store.recomputeLoads(days: Set(LocalDate.range(first, through: today)), engine: engine)
        let again = try await store.recomputeLoads(days: moved, engine: engine)

        #expect(again.isEmpty)
        #expect(try await store.hasDerivedMetrics())
        #expect(try await store.workoutPeaks().count >= 8)
        let dashboard = try await store.dashboard(for: today, engine: engine)
        #expect(dashboard.recovery.score != nil)
        #expect(!(try await store.allTrainings()).isEmpty)
        #expect(!(try await store.journalInput()).workouts.isEmpty)
    }

    @Test func daysAndTrainingsOfAnOlderVersionAskForANewPass() async throws {
        let now = date("2026-11-28T11:30:00Z")
        let demo = DemoData(now: now, timeZone: berlin)
        let store = try LocalStore.inMemory(timeZone: berlin)
        _ = try await store.apply(demo.batch, anchor: SyncAnchor(), importerID: "demo")
        let days = Set(LocalDate.range(try #require(try await store.earliestDataDay()), through: LocalDate(now, in: berlin)))
        _ = try await store.recomputeLoads(days: days, engine: MetricsEngine(settings: demo.settings, timeZone: berlin))
        #expect(try await store.hasDerivedMetrics())

        for table in ["daily_load", "training"] {
            try await store.write { db in try db.execute(sql: "UPDATE \(table) SET version = version - 1 WHERE rowid = (SELECT MIN(rowid) FROM \(table))") }
            #expect(try await store.hasDerivedMetrics() == false)
            try await store.write { db in try db.execute(sql: "UPDATE \(table) SET version = version + 1 WHERE version < \(LocalStore.derivedVersion)") }
            #expect(try await store.hasDerivedMetrics())
        }
    }

    @Test func aDailyLoadFromBeforeTheRenameSurvivesTheMigrationAndAsksForANewPass() async throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v4-track-deletions")
        try await queue.write { db in
            try db.execute(sql: "INSERT INTO daily_load (day, trimp, strain, peaks, maxHeartRate, version) VALUES ('2026-11-20', 120, 12.7, x'5b5d', 180, 2)")
            try db.execute(sql: "INSERT INTO training (id, day, start, maxHeartRate, payload) VALUES ('ride', '2026-11-19', 0, 180, x'7b7d')")
        }

        try AppDatabase.migrator.migrate(queue)
        let store = LocalStore(writer: queue, timeZone: utc)

        let loads = try await store.dailyLoads()
        #expect(loads.map(\.exertion) == [12.7])
        #expect(loads.map(\.load.trimp) == [120])
        #expect(try await store.hasDerivedMetrics() == false)
        #expect(try await store.allTrainings().isEmpty)
    }

    @Test func trainingsStoredUnderTheOldNameComeBackWithOneFullPass() async throws {
        let now = date("2026-11-28T11:30:00Z")
        let demo = DemoData(now: now, timeZone: berlin)
        let engine = MetricsEngine(settings: demo.settings, timeZone: berlin)
        let store = try LocalStore.inMemory(timeZone: berlin)
        _ = try await store.apply(demo.batch, anchor: SyncAnchor(), importerID: "demo")
        let days = Set(LocalDate.range(try #require(try await store.earliestDataDay()), through: LocalDate(now, in: berlin)))
        _ = try await store.recomputeLoads(days: try await store.recomputeLoads(days: days, engine: engine), engine: engine)
        let trainings = try await store.allTrainings()
        let loads = try await store.dailyLoads().map(\.exertion)

        try await store.write { db in
            try db.execute(sql: #"UPDATE training SET version = 0, payload = CAST(replace(CAST(payload AS TEXT), '"exertion":', '"strain":') AS BLOB)"#)
            try db.execute(sql: "UPDATE daily_load SET version = 2, exertion = exertion * 0.21")
        }
        #expect(try await store.allTrainings().isEmpty)
        #expect(try await store.hasDerivedMetrics() == false)

        _ = try await store.recomputeLoads(days: days, engine: engine)

        #expect(try await store.hasDerivedMetrics())
        #expect(try await store.allTrainings() == trainings)
        #expect(try await store.dailyLoads().map(\.exertion) == loads)
    }

    @Test func dayPackagesFromTheStoreMatchThoseFromTheImportedRecords() async throws {
        let now = date("2026-11-28T11:30:00Z")
        let demo = DemoData(now: now, timeZone: berlin)
        let store = try LocalStore.inMemory(timeZone: berlin)
        _ = try await store.apply(demo.batch, anchor: SyncAnchor(), importerID: "demo")
        let day = LocalDate(now, in: berlin).adding(days: -3)

        let records = try await store.dayRecords(for: day, timeZone: berlin)
        let fromStore = try DayPackageCodec.encode(DayPackage(day: day, timeZone: berlin, workouts: records.workouts, nights: records.nights,
                                                              activities: records.activities, heartRates: records.heartRates, vitals: records.vitals,
                                                              mindful: records.mindful, daylight: records.daylight))
        let batch = demo.batch
        let direct = try DayPackageCodec.encode(DayPackage(day: day, timeZone: berlin, workouts: batch.workouts, nights: batch.nights,
                                                           activities: batch.activities, heartRates: batch.heartRates, vitals: batch.vitals,
                                                           mindful: batch.mindful, daylight: batch.daylight))
        #expect(fromStore.hash == direct.hash)
    }
}

@Suite("Tracks")
struct TrackTests {
    @Test func aTrackComesBackAsStoredAndGoesWithItsRecording() async throws {
        let store = try LocalStore.inMemory(timeZone: utc)
        let run = workout("uuid-1", "2026-11-20T08:00:00Z")
        let points = (0..<120).map { second in
            WorkoutTrack.Point(time: date("2026-11-20T08:00:00Z").addingTimeInterval(Double(second)), latitude: 10.123456 + Double(second) * 1e-5,
                               longitude: -20.654321 - Double(second) * 1e-5, altitude: second.isMultiple(of: 2) ? 300.25 : nil)
        }
        let track = WorkoutTrack(workout: run.ref, points: points)

        _ = try await store.apply(ImportBatch(workouts: [run], tracks: [track]), anchor: SyncAnchor(), importerID: "x")

        #expect(try await store.track(of: run.ref) == track)
        #expect(try await store.trackStarts([run.ref, SourceRef(source: .appleWatch, recordID: "other")]) == [run.ref: track.start!])
        _ = try await store.apply(ImportBatch(deleted: [.healthKit(uuid: "uuid-1")]), anchor: SyncAnchor(), importerID: "x")
        #expect(try await store.track(of: run.ref) == nil)
    }

    @Test func anUploadedTrackWhoseRecordingGoesIsQueuedForRemoval() async throws {
        let store = try LocalStore.inMemory(timeZone: utc)
        let uploaded = workout("uuid-1", "2026-11-20T08:00:00Z"), local = workout("uuid-2", "2026-11-21T08:00:00Z")
        let point = WorkoutTrack.Point(time: date("2026-11-20T08:00:00Z"), latitude: 1, longitude: 2)
        _ = try await store.apply(ImportBatch(workouts: [uploaded, local], tracks: [WorkoutTrack(workout: uploaded.ref, points: [point]),
                                                                                 WorkoutTrack(workout: local.ref, points: [point])]),
                                  anchor: SyncAnchor(), importerID: "x")
        try await store.markTracksUploaded([uploaded.ref])

        _ = try await store.apply(ImportBatch(deleted: [.healthKit(uuid: "uuid-1"), .healthKit(uuid: "uuid-2")]), anchor: SyncAnchor(), importerID: "x")

        #expect(try await store.deletedTracks(limit: 10) == [uploaded.ref])
        try await store.markTracksDeleted([uploaded.ref])
        #expect(try await store.deletedTracks(limit: 10).isEmpty)
    }
}
