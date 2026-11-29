import Foundation
import Testing
@testable import SpartakusCore

@Suite("Fine heart rate")
struct FineHeartRateTests {
    let start = Fixtures.date("2026-11-20T08:00:00Z")

    private func samples(_ source: DataSource, every seconds: Double, for duration: Double, from offset: Double = 0,
                         bpm: (Double) -> Double, context: HeartRateContext = .workout) -> [HeartRateSample] {
        stride(from: offset, to: offset + duration, by: seconds).map { second in
            HeartRateSample(ref: SourceRef(source: source, recordID: "\(source.rawValue)-\(Int(second))"),
                            timestamp: start.addingTimeInterval(second), bpm: bpm(second), context: context)
        }
    }

    @Test func readingsKeepEverySampleOfTheSourceChosenForTheMinute() {
        let watch = samples(.appleWatch, every: 5, for: 60, bpm: { 100 + $0 })
        let oura = samples(.ouraAPI, every: 30, for: 60, bpm: { _ in 90 })

        let readings = HeartRateDeduplicator().readings(watch + oura)

        #expect(readings.count == 12)
        #expect(Set(readings.map(\.source)) == [.appleWatch])
        #expect(readings.map(\.start) == watch.map(\.timestamp))
        #expect(readings.map(\.bpm).max() == 155)
    }

    /// Exertion from minute means, for comparison.
    private func minuteExertion(_ heartRates: [HeartRateSample], workout: Workout, bounds: HeartRateBounds) -> WorkoutExertion {
        let engine = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.utc)
        let clusters = engine.clusters([workout], overrides: [])
        return ExertionCalculator(bounds: bounds).workoutExertion(over: workout.interval, minutes: engine.heartRateMinutes(heartRates, clusters: clusters))
    }

    @Test func oneSamplePerMinuteGivesTheSameExertionAsMinuteMeans() {
        let workout = Workout(ref: SourceRef(source: .appleWatch, recordID: "w"), activityName: "Laufen",
                              start: start, end: start.addingTimeInterval(3600))
        let heartRates = samples(.appleWatch, every: 60, for: 3600, bpm: { 120 + ($0 / 60).truncatingRemainder(dividingBy: 40) })
        let bounds = HeartRateBounds(max: 190, resting: 55)

        let exertion = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.utc)
            .compute(day: LocalDate(start, in: Fixtures.utc), workouts: [workout], heartRates: heartRates, overrides: [], bounds: bounds)
            .workouts[0].exertion

        var withoutPeak = exertion
        withoutPeak.peak = nil
        #expect(withoutPeak == minuteExertion(heartRates, workout: workout, bounds: bounds))
    }

    @Test func samplesShowWhatAMinuteMeanHides() {
        // Intervals of 30 s hard, 30 s easy: every minute averages to zone 2, the samples reach zone 5.
        let workout = Workout(ref: SourceRef(source: .appleWatch, recordID: "w"), activityName: "Laufen",
                              start: start, end: start.addingTimeInterval(1200))
        let heartRates = samples(.appleWatch, every: 5, for: 1200, bpm: { $0.truncatingRemainder(dividingBy: 60) < 30 ? 180 : 100 })
        let bounds = HeartRateBounds(max: 190, resting: 55)

        let minutes = minuteExertion(heartRates, workout: workout, bounds: bounds)
        let fine = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.utc)
            .compute(day: LocalDate(start, in: Fixtures.utc), workouts: [workout], heartRates: heartRates, overrides: [], bounds: bounds)
            .workouts[0].exertion

        #expect(minutes.maxHeartRate == 140)
        #expect(fine.maxHeartRate == 180)
        #expect((minutes.secondsInZone[5] ?? 0) == 0)
        #expect((fine.secondsInZone[5] ?? 0) >= 590)
        // TRIMP is convex in heart rate: alternating hard and easy costs more than its mean.
        #expect(fine.trimp > minutes.trimp)
    }
}

@Suite("Chart thinning")
struct ChartThinningTests {
    @Test func keepsEveryPeakAndDipWithFewerPoints() {
        let start = Fixtures.date("2026-11-20T08:00:00Z")
        func bpm(_ second: Int) -> Double {
            if second == 1234 { return 191 }
            if second == 2345 { return 88 }
            return 140 + Double(second % 10)
        }
        let points: [HeartRateMinute] = (0..<3600).map { second in
            HeartRateMinute(start: start.addingTimeInterval(Double(second)), bpm: bpm(second), source: .appleWatch, isWorkout: true)
        }

        let thinned = ChartThinning.minMax(points, buckets: 300)

        #expect(thinned.count <= 600)
        #expect(thinned.map(\.bpm).max() == 191)
        #expect(thinned.map(\.bpm).min() == 88)
        #expect(thinned.map(\.start) == thinned.map(\.start).sorted())
    }

    @Test func leavesShortSeriesAlone() {
        let start = Fixtures.date("2026-11-20T08:00:00Z")
        let points = (0..<30).map { HeartRateMinute(start: start.addingTimeInterval(Double($0) * 60), bpm: 120, source: .appleWatch, isWorkout: true) }
        #expect(ChartThinning.minMax(points) == points)
    }
}
