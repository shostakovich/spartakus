import Foundation
import Testing
@testable import SpartakusCore

@Suite("Training history")
struct TrainingHistoryTests {
    let now = Fixtures.date("2026-11-25T12:00:00Z")
    let today = LocalDate(year: 2026, month: 11, day: 25)

    @Test func chunksStartWithTheRegularWindowThenGoBackAYearAtATime() {
        let backfill = HistoryBackfill.trainings
        var tokens: [String: Data] = [:]
        var chunks: [ClosedRange<LocalDate>] = []
        while let chunk = backfill.nextChunk(tokens: tokens, today: today, historyDays: 1000, regularHistoryDays: 120, chunkDays: 365) {
            #expect(backfill.rereadsRegularWindow(tokens) == chunks.isEmpty)
            chunks.append(chunk)
            backfill.markCovered(&tokens, from: chunk.lowerBound)
        }
        #expect(chunks.first == today.adding(days: -120)...today)
        #expect(chunks.dropFirst().first?.upperBound == today.adding(days: -121))
        #expect(chunks.last?.lowerBound == today.adding(days: -1000))
        #expect(chunks.count == 4)
        for (newer, older) in zip(chunks, chunks.dropFirst()) {
            #expect(older.upperBound.adding(days: 1) == newer.lowerBound)
        }
        #expect(HistoryBackfill.nights.coveredFrom(tokens) == nil)
    }

    @Test func anInterruptedHistoryResumesWithTheNextChunk() {
        let backfill = HistoryBackfill.trainings
        var tokens: [String: Data] = [:]
        let first = backfill.nextChunk(tokens: tokens, today: today, historyDays: 1000, regularHistoryDays: 120, chunkDays: 365)!
        backfill.markCovered(&tokens, from: first.lowerBound)
        let second = backfill.nextChunk(tokens: tokens, today: today, historyDays: 1000, regularHistoryDays: 120, chunkDays: 365)!

        // The app stops before the second chunk is stored and starts again two days later.
        let resumed = backfill.nextChunk(tokens: tokens, today: today.adding(days: 2), historyDays: 1000, regularHistoryDays: 120, chunkDays: 365)

        #expect(resumed?.upperBound == second.upperBound)
        #expect(!backfill.rereadsRegularWindow(tokens))
    }

    @Test func aHistoryStoredWithoutRouteAccessIsReadAgain() {
        let backfill = HistoryBackfill.trainings
        let earlier = ["workoutsBackfilledFrom.v1": Data("2016-11-27".utf8)]

        #expect(backfill.rereadsRegularWindow(earlier))
        #expect(backfill.nextChunk(tokens: earlier, today: today, historyDays: 1000, regularHistoryDays: 120, chunkDays: 365)
            == today.adding(days: -120)...today)
    }

    func ouraWorkout(_ id: String, _ activity: String, _ start: String, _ end: String) -> OuraWorkout {
        OuraWorkout(id: id, activity: activity, calories: 400, distance: 20_000, startDatetime: start, endDatetime: end)
    }

    func ouraImporter(_ client: MockOuraFetching) -> OuraImporter {
        OuraImporter(client: client, timeZone: Fixtures.utc, initialHistoryDays: 120, nightHistoryDays: 1000, now: { [now] in now })
    }

    @Test func ouraRereadsStoredTrainingsThenLoadsOldOnesWithTheirHeartRate() async throws {
        let client = MockOuraFetching()
        client.workoutList = [ouraWorkout("recent", "cycling", "2026-10-01T08:00:00+00:00", "2026-10-01T09:00:00+00:00"),
                              ouraWorkout("old", "running", "2025-09-10T07:00:00+00:00", "2025-09-10T07:30:00+00:00")]
        client.heartRates = [OuraHeartRate(bpm: 150, source: "workout", timestamp: "2025-09-10T07:10:05+00:00"),
                             OuraHeartRate(bpm: 154, source: "workout", timestamp: "2025-09-10T07:10:35+00:00"),
                             OuraHeartRate(bpm: 60, source: "awake", timestamp: "2025-09-10T12:00:00+00:00")]
        let importer = ouraImporter(client)
        let anchor = SyncAnchor(lastSync: Fixtures.date("2026-11-24T06:00:00Z"))
        #expect(try await importer.backfillChunk(.trainings, since: nil) == nil)

        let regular = try #require(try await importer.backfillChunk(.trainings, since: anchor))
        #expect(regular.batch.workouts.map(\.ref.recordID) == ["recent"])
        #expect(regular.batch.workouts.first?.activityType == .cycling)
        #expect(regular.batch.heartRates.isEmpty)
        #expect(regular.batch.replacing == [ReplaceScope(sources: [.ouraAPI], kind: .workout,
                                                         interval: HistoryBackfill.interval(today.adding(days: -120)...today, in: Fixtures.utc))])
        #expect(!client.calls.current.contains { $0.hasPrefix("heartrate") })

        let older = try #require(try await importer.backfillChunk(.trainings, since: regular.anchor))
        #expect(older.batch.workouts.map(\.ref.recordID) == ["old"])
        #expect(older.batch.heartRates.map(\.bpm) == [150, 154])
        #expect(older.batch.heartRates.allSatisfy { $0.context == .workout })
        #expect(older.batch.replacing.map(\.kind) == [.workout])
        #expect(older.batch.nights.isEmpty)
        // One request per 30 days with a training, none for the empty rest of the year.
        #expect(client.calls.current.filter { $0.hasPrefix("heartrate") }.count == 1)
    }

    @Test func backfillLoadsNightsThenTrainingsAndKeepsAllDayHeartRate() async throws {
        let client = MockOuraFetching()
        client.workoutList = [ouraWorkout("old", "running", "2025-03-10T07:00:00+00:00", "2025-03-10T07:30:00+00:00"),
                              ouraWorkout("stored", "running", "2026-06-01T07:00:00+00:00", "2026-06-01T07:30:00+00:00")]
        client.heartRates = [OuraHeartRate(bpm: 150, source: "workout", timestamp: "2025-03-10T07:10:00+00:00"),
                             OuraHeartRate(bpm: 140, source: "workout", timestamp: "2026-06-01T07:10:00+00:00")]
        let store = MockStore()
        store.anchors.withValue { $0["oura"] = SyncAnchor(lastSync: Fixtures.date("2026-11-24T06:00:00Z")) }
        // All-day heart rate from the first sync reaches back to May 2026: that training already has its heart rate.
        store.firstAllDayHeartRates = [.ouraAPI: Fixtures.date("2026-05-01T00:00:00Z")]

        var kinds: [HistoryBackfill.Kind?] = []
        var coordinator = SyncCoordinator(importers: [ouraImporter(client)], store: store, timeZone: Fixtures.utc)
        while true {
            let step = await coordinator.backfillStep()
            guard step.progressed else { break }
            kinds.append(step.kind)
            // Interrupted after three steps: a new run continues from the stored anchor.
            if kinds.count == 3 { coordinator = SyncCoordinator(importers: [ouraImporter(client)], store: store, timeZone: Fixtures.utc) }
        }

        #expect(Array(kinds.prefix(7)) == [.nights, .nights, .nights, .trainings, .trainings, .trainings, .trainings])
        // Then all-day heart rate, four weeks per step, back as far as the nights: (1000 − 120) days.
        #expect(kinds.dropFirst(7).allSatisfy { $0 == .heartRate })
        #expect(kinds.count == 7 + 32)
        let trainingHeartRates = store.applied.current.map(\.1).filter { $0.replacing.contains { $0.kind == .workout } }.flatMap(\.heartRates)
        #expect(trainingHeartRates.map(\.timestamp) == [Fixtures.date("2025-03-10T07:10:00Z")])
        // The heart rate pass keeps everything in its chunks: it replaces them, so nothing may be dropped.
        let allDay = store.applied.current.map(\.1).filter { $0.replacing.contains { $0.kind == .heartRate } }.flatMap(\.heartRates)
        #expect(Set(allDay.map(\.timestamp)) == [Fixtures.date("2025-03-10T07:10:00Z"), Fixtures.date("2026-06-01T07:10:00Z")])
        let workoutChunks = store.applied.current.map(\.1).filter { $0.replacing.contains { $0.kind == .workout } }
        #expect(workoutChunks.flatMap(\.workouts).map(\.ref.recordID).sorted() == ["old", "stored"])
    }

    @Test func workoutHeartRateKeepsEverySampleInsideTheTrainings() {
        let workout = Fixtures.workout(.appleWatch, "w", "running", "2019-05-01T10:00:00Z", "2019-05-01T10:30:00Z")
        let samples = [Fixtures.hr(.appleWatch, "a", "2019-05-01T10:05:00Z", 140), Fixtures.hr(.appleWatch, "b", "2019-05-01T10:05:30Z", 146),
                       Fixtures.hr(.appleWatch, "c", "2019-05-01T10:06:10Z", 150), Fixtures.hr(.appleWatch, "d", "2019-05-01T11:00:00Z", 90)]

        let inside = WorkoutHeartRate.inside(samples, workouts: [workout])

        #expect(inside.map(\.bpm) == [140, 146, 150])
        #expect(inside.map(\.timestamp) == samples.prefix(3).map(\.timestamp))
        #expect(inside.allSatisfy { $0.context == .workout && $0.source == .appleWatch })
        // Their series identity: loading the chunk again replaces them.
        #expect(WorkoutHeartRate.inside(samples, workouts: [workout]).map(\.ref) == inside.map(\.ref))
    }

    @Test func oldDaysGetOnlyTheirTrainings() {
        let boundary = LocalDate(year: 2026, month: 7, day: 1)
        let days: Set<LocalDate> = [LocalDate(year: 2019, month: 5, day: 1), boundary.adding(days: -1), boundary,
                                    today, today.adding(days: 1)]

        let derived = DerivedDays(days, allDayHeartRateFrom: boundary, today: today)

        #expect(derived.trainingsOnly == [LocalDate(year: 2019, month: 5, day: 1), boundary.adding(days: -1)])
        #expect(derived.full == [boundary, today])
        #expect(DerivedDays(days, allDayHeartRateFrom: nil, today: today).full.isEmpty)
        #expect(DerivedDays(days, allDayHeartRateFrom: nil, today: today).trainingsOnly.count == 4)
    }

    @Test func oldTrainingsGetTheirEffortFromWorkoutHeartRate() {
        let engine = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.utc)
        let workout = Fixtures.workout(.appleWatch, "w", "running", "2019-05-01T10:00:00Z", "2019-05-01T10:30:00Z")
        let raw = (0..<30).map { Fixtures.hr(.appleWatch, "h\($0)", "2019-05-01T10:\(String(format: "%02d", $0)):00Z", 160, .workout) }

        let result = engine.compute(day: LocalDate(year: 2019, month: 5, day: 1), workouts: [workout],
                                    heartRates: WorkoutHeartRate.inside(raw, workouts: [workout]), overrides: [],
                                    bounds: engine.bounds(nights: [], asOf: LocalDate(year: 2019, month: 5, day: 1)))

        #expect((result.workouts.first?.training.effort ?? 0) > 0)
    }

    @Test func oldDaysShowTheirTrainingsButNoDayExertionOrTrainingLoad() throws {
        let engine = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.utc)
        let day = LocalDate(year: 2019, month: 5, day: 1), boundary = LocalDate(year: 2026, month: 7, day: 1)
        let workout = Fixtures.workout(.appleWatch, "w", "running", "2019-05-01T10:00:00Z", "2019-05-01T10:30:00Z")
        let raw = (0..<30).map { Fixtures.hr(.appleWatch, "h\($0)", "2019-05-01T10:\(String(format: "%02d", $0)):00Z", 160, .workout) }
        #expect(!DerivedDays.hasDayValues(day, allDayHeartRateFrom: boundary))
        #expect(!DerivedDays.hasDayValues(day, allDayHeartRateFrom: nil))
        #expect(DerivedDays.hasDayValues(boundary, allDayHeartRateFrom: boundary))

        let dashboard = engine.dashboard(day: day, workouts: [workout], heartRates: WorkoutHeartRate.inside(raw, workouts: [workout]),
                                         overrides: [], nights: [], loads: [], hasDayValues: false)

        #expect(dashboard.exertion == nil)
        #expect(dashboard.load == nil)
        #expect(dashboard.target == nil)
        #expect(dashboard.recovery.score == nil)
        #expect((dashboard.workouts.first?.training.effort ?? 0) > 0)
    }
}

@Suite("Training history in day packages")
struct TrainingHistoryPackageTests {
    @Test func aReceiverMirrorsTheHistoryOfTheSourceDevice() async throws {
        let day = LocalDate(year: 2019, month: 5, day: 1)
        var workout = Fixtures.workout(.appleWatch, "w", "running", "2019-05-01T10:00:00Z", "2019-05-01T10:30:00Z")
        workout.activityType = .running
        workout.hasRoute = true
        workout.distanceMeters = 6_000
        let raw = (0..<30).map { Fixtures.hr(.appleWatch, "h\($0)", "2019-05-01T10:\(String(format: "%02d", $0)):20Z", 150, .workout) }
        let heartRates = WorkoutHeartRate.inside(raw, workouts: [workout])
        let source = MockPackageSource()
        source.range = day...day.adding(days: 1)
        source.records[day] = DayRecords(workouts: [workout], heartRates: heartRates)
        let cloud = MockPackageStore()

        try await PackageUploader(local: source, remote: cloud, timeZone: Fixtures.utc).upload(changedDays: [])
        cloud.changes = PackageChanges(packages: cloud.uploads.current.flatMap { $0 }, token: nil)
        let received = try await CloudImporter(remote: cloud).importChanges(since: nil).batch

        #expect(received.workouts == [workout])
        #expect(Set(received.heartRates.map(\.timestamp)) == Set(heartRates.map(\.timestamp)))
        #expect(received.heartRates.allSatisfy { $0.context == .workout && $0.bpm == 150 })
        #expect(received.affectedDays(in: Fixtures.utc).contains(day))
    }
}

@Suite("Heart rate history")
struct HeartRateHistoryTests {
    let today = LocalDate(year: 2026, month: 11, day: 25)

    @Test func theRecentWindowComesFirstAndTheRestContinuesFromIt() {
        var tokens: [String: Data] = [:]
        var recent: [ClosedRange<LocalDate>] = []
        while let chunk = HistoryBackfill.recentHeartRate.nextChunk(tokens: tokens, today: today, historyDays: 3650, regularHistoryDays: 14, chunkDays: 14) {
            recent.append(chunk)
            HistoryBackfill.recentHeartRate.markCovered(&tokens, from: chunk.lowerBound)
        }
        #expect(recent.first?.upperBound == today.adding(days: -15))
        #expect(recent.last?.lowerBound == today.adding(days: -120))

        let next = HistoryBackfill.heartRate.nextChunk(tokens: tokens, today: today, historyDays: 3650, regularHistoryDays: 14, chunkDays: 14)
        #expect(next?.upperBound == today.adding(days: -121))
        // A source whose regular window already covers 120 days (Oura) has nothing recent to fetch.
        #expect(HistoryBackfill.recentHeartRate.nextChunk(tokens: [:], today: today, historyDays: 3650, regularHistoryDays: 120, chunkDays: 28) == nil)
    }
}

@Suite("Heart rate history keeps what it replaces")
struct HeartRateHistoryReplaceTests {
    @Test func aFullResyncOfTheHistoryKeepsTheHeartRateItReplaces() async {
        let now = Fixtures.date("2026-11-25T12:00:00Z")
        let client = MockOuraFetching()
        client.heartRates = [OuraHeartRate(bpm: 58, source: "awake", timestamp: "2025-03-10T07:10:00+00:00")]
        let store = MockStore()
        store.anchors.withValue { $0["oura"] = SyncAnchor(lastSync: Fixtures.date("2026-11-24T06:00:00Z")) }
        // A full resync starts the history over while years of all-day heart rate are stored.
        store.firstAllDayHeartRates = [.ouraAPI: Fixtures.date("2017-01-01T00:00:00Z")]
        let importer = OuraImporter(client: client, timeZone: Fixtures.utc, initialHistoryDays: 120, nightHistoryDays: 1000, now: { now })
        let coordinator = SyncCoordinator(importers: [importer], store: store, timeZone: Fixtures.utc)

        while await coordinator.backfillStep().progressed {}

        let chunk = store.applied.current.map(\.1).first { batch in
            batch.replacing.contains { $0.kind == .heartRate && $0.interval.contains(Fixtures.date("2025-03-10T07:10:00Z")) }
        }
        #expect(chunk?.heartRates.map(\.timestamp) == [Fixtures.date("2025-03-10T07:10:00Z")])
    }
}
