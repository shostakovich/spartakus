import Foundation
import Testing
@testable import SpartakusCore

/// A store in memory, as the app's database would answer.
final class FakeDerivedStore: DerivedStoreAccess {
    var workouts: [Workout]
    var heartRates: [HeartRateSample]
    var nightRecords: [NightlyRecovery]
    let timeZone: TimeZone
    private(set) var saved: [LocalDate: DerivedDay] = [:]

    init(_ batch: ImportBatch, timeZone: TimeZone) {
        workouts = batch.workouts
        heartRates = batch.heartRates.sorted { $0.timestamp < $1.timestamp }
        nightRecords = batch.nights
        self.timeZone = timeZone
    }

    func allDayHeartRateDay() throws -> LocalDate? {
        heartRates.first { $0.context != .workout }.map { LocalDate($0.timestamp, in: timeZone) }
    }

    func trainingDays(from first: LocalDate, through last: LocalDate) throws -> Set<LocalDate> {
        var days = Set<LocalDate>()
        for workout in workouts {
            let day = LocalDate(workout.start, in: timeZone)
            if day >= first.adding(days: -1), day <= last.adding(days: 1) { days.formUnion([day.adding(days: -1), day, day.adding(days: 1)]) }
        }
        days.formUnion(saved.values.filter { !$0.trainings.isEmpty }.map(\.day))
        return days
    }

    func nights(from first: LocalDate, through last: LocalDate) throws -> [NightlyRecovery] {
        nightRecords.filter { $0.night >= first && $0.night <= last }
    }

    func overrides() throws -> [DedupOverride] { [] }

    func workoutPeaks() throws -> [WorkoutPeak] {
        saved.values.flatMap { day in day.trainings.compactMap { training in training.peakHeartRate.map { WorkoutPeak(day: day.day, bpm: $0) } } }
    }

    func dayInput(_ day: LocalDate) throws -> (workouts: [Workout], heartRates: [HeartRateSample]) {
        let interval = day.interval(in: timeZone)
        let around = DateInterval(start: interval.start.addingTimeInterval(-86_400), end: interval.end.addingTimeInterval(86_400))
        let inside = workouts.filter { $0.end > around.start && $0.start < around.end }
        let start = min(inside.map(\.start).min() ?? interval.start, interval.start).addingTimeInterval(-900)
        let end = max(inside.map(\.end).max() ?? interval.end, interval.end)
        return (inside, try heartRates(in: DateInterval(start: start, end: end)))
    }

    func heartRates(in interval: DateInterval) throws -> [HeartRateSample] {
        heartRates.filter { $0.timestamp >= interval.start && $0.timestamp < interval.end }
    }

    func usedMaxHeartRates() throws -> [LocalDate: Double] { saved.mapValues(\.maxHeartRate) }

    func save(_ day: DerivedDay) throws { saved[day.day] = day }
}

@Suite("Recomputing loads")
struct LoadRecomputerTests {
    let pipeline = DemoPipeline()

    private func everyDay(_ store: FakeDerivedStore) -> Set<LocalDate> {
        let first = LocalDate(store.heartRates.first!.timestamp, in: store.timeZone)
        return Set(LocalDate.range(first, through: pipeline.today))
    }

    @Test func aFullPassFromEmptyLeavesNoDayStale() throws {
        let store = FakeDerivedStore(pipeline.data.batch, timeZone: pipeline.engine.timeZone)
        let recomputer = LoadRecomputer(engine: pipeline.engine)

        let moved = try recomputer.recompute(everyDay(store), today: pipeline.today, in: store)
        // Oldest first: the phase's first days bridged before its eighth peak was known.
        #expect(!moved.isEmpty)
        #expect(try recomputer.recompute(moved, today: pipeline.today, in: store).isEmpty)

        let peaks = try store.workoutPeaks()
        #expect(peaks.count >= 8)
        #expect(pipeline.engine.staleMaxHeartRateDays(used: try store.usedMaxHeartRates(), peaks: peaks).isEmpty)
    }

    @Test func aLaterHardTrainingMovesTheDaysItsPeakReaches() throws {
        var batch = pipeline.data.batch
        let store = FakeDerivedStore(batch, timeZone: pipeline.engine.timeZone)
        let recomputer = LoadRecomputer(engine: pipeline.engine)
        let moved = try recomputer.recompute(everyDay(store), today: pipeline.today, in: store)
        _ = try recomputer.recompute(moved, today: pipeline.today, in: store)
        let before = try store.usedMaxHeartRates()

        // Three all-out efforts in the phase: a peak only reaches the days after it, and with three of them the
        // k-th highest peak (k = 3 for the demo's trainings) rises.
        let efforts = [-10, -5, -1].map { pipeline.today.adding(days: $0) }.enumerated().map { index, day in
            let start = day.startDate(in: store.timeZone).addingTimeInterval(6 * 3600)
            let workout = Workout(ref: SourceRef(source: .appleWatch, recordID: "all-out-\(index)"), activityName: "Laufen",
                                  start: start, end: start.addingTimeInterval(600))
            let samples = (0..<120).map { step in
                HeartRateSample(seriesSource: .appleWatch, bundleID: nil, timestamp: start.addingTimeInterval(Double(step) * 5),
                                bpm: 120 + Double(step) * 0.5, context: .workout)
            }
            return (day, workout, samples)
        }
        batch.workouts += efforts.map(\.1)
        store.workouts = batch.workouts
        store.heartRates = (store.heartRates + efforts.flatMap(\.2)).sorted { $0.timestamp < $1.timestamp }

        let changed = try recomputer.recompute(Set(efforts.map(\.0)), today: pipeline.today, in: store)
        let after = try store.usedMaxHeartRates()

        #expect(!changed.isEmpty)
        #expect(changed.allSatisfy { $0 >= efforts[0].0 })
        #expect(changed.allSatisfy { before[$0] != nil })
        _ = try recomputer.recompute(changed, today: pipeline.today, in: store)
        #expect(try store.usedMaxHeartRates()[pipeline.today]! > after[pipeline.today.adding(days: -11)]!)
    }
}
