import Foundation
import Testing
@testable import SpartakusCore

@Suite("Training peak")
struct WorkoutPeakFinderTests {
    let start = Fixtures.date("2026-11-20T08:00:00Z")
    var interval: DateInterval { DateInterval(start: start, duration: 1800) }
    let finder = WorkoutPeakFinder()

    /// One sample every `seconds` from the start, `bpm` by second.
    private func series(_ source: DataSource = .appleWatch, every seconds: Double = 5, for duration: Double = 1200,
                        bpm: (Double) -> Double) -> [HeartRateSample] {
        stride(from: 0, to: duration, by: seconds).map { second in
            HeartRateSample(ref: SourceRef(source: source, recordID: "\(source.rawValue)-\(Int(second))"),
                            timestamp: start.addingTimeInterval(second), bpm: bpm(second), context: .workout)
        }
    }

    @Test func isTheHighestValueHeldForTenSeconds() {
        // A gradual climb to 175, then 178 held for 20 s, then down again.
        let climb = series { second in second < 600 ? 120 + second / 600 * 55 : (second < 620 ? 178 : 150) }
        #expect(finder.peak(climb, in: interval) == 178)
    }

    @Test func aSingleHighSampleIsNotHeld() {
        let spike = series { second in second == 600 ? 200 : 150 }
        #expect(finder.peak(spike, in: interval) == 150)
    }

    @Test func aJumpOfMoreThan25BeatsWithinFiveSecondsIsAnArtefact() {
        // Two samples of 210 five seconds apart hold ten seconds, but they jump straight up from 140.
        let pair = series { second in second == 600 || second == 605 ? 210 : 140 }
        #expect(finder.peak(pair, in: interval) == 140)
    }

    @Test func aCoarseSourceGivesNoPeak() {
        let everyMinute = series(.garminViaHealthKit, every: 60) { _ in 170 }
        #expect(finder.peak(everyMinute, in: interval) == nil)
    }

    @Test func twoSourcesFarApartCountWithTheLowerPeak() {
        let watch = series(.appleWatch) { _ in 168 }
        let strap = series(.garminViaHealthKit, every: 2) { _ in 190 }
        let close = series(.garminViaHealthKit, every: 2) { _ in 175 }

        #expect(finder.peak(watch + strap, in: interval) == 168)
        #expect(finder.peak(watch + close, in: interval) == 175)
    }

    @Test func theWindowStaysWithinOneSource() {
        // Each source alone never holds 185; alternating samples of both would.
        let watch = series(.appleWatch, every: 10) { second in second == 600 ? 185 : 150 }
        let strap = series(.garminViaHealthKit, every: 10) { second in second == 600 ? 185 : 150 }
            .map { var sample = $0; sample.timestamp += 5; return sample }
        #expect(finder.peak(watch + strap, in: interval) == 150)
    }

    @Test func twoReadingsAMinuteApartAreNotHeld() {
        // The watch drops out: 600 s (195) and 660 s (193) with nothing around them, the rest at 150 every 5 s.
        let dropOut = series { second in second == 600 ? 195 : (second == 660 ? 193 : 150) }
            .filter { sample in
                let second = sample.timestamp.timeIntervalSince(start)
                return second <= 540 || second == 600 || second >= 660
            }
        #expect(finder.peak(dropOut, in: interval) == 150)
    }

    @Test func twoAppsUnderOneSourceDontHoldAPeakTogether() {
        // Polar and Wahoo both land in "other Health": each alone never holds 185, interleaved they would.
        func app(_ bundle: String, offset: Double) -> [HeartRateSample] {
            stride(from: offset, to: 1200, by: 10).map { second in
                HeartRateSample(seriesSource: .otherHealthKit, bundleID: bundle, timestamp: start.addingTimeInterval(second),
                                bpm: second == 600 || second == 605 ? 185 : 150, context: .workout)
            }
        }
        #expect(finder.peak(app("polar", offset: 0) + app("wahoo", offset: 5), in: interval) == 150)
    }

    @Test func aGapBreaksTheRun() {
        // 182 at 600 s, then nothing for 15 minutes (longer than a sample is held), then 182 again.
        let gappy = series { second in second == 600 || second == 1500 ? 182 : 150 }
            .filter { $0.timestamp.timeIntervalSince(start) <= 600 || $0.timestamp.timeIntervalSince(start) >= 1500 }
        #expect(finder.peak(gappy, in: interval) == 150)
    }
}

@Suite("Max heart rate per day")
struct MaxHeartRatePerDayTests {
    let today = LocalDate(year: 2026, month: 11, day: 20)
    func d(_ offset: Int) -> LocalDate { today.adding(days: offset) }

    func engine(_ phases: [MedicationPhase] = []) -> MetricsEngine {
        var settings = MetricsSettings()
        settings.profile = UserProfile(age: 40, maxHeartRateSource: .workouts)
        settings.medication.phases = phases
        return MetricsEngine(settings: settings, timeZone: Fixtures.utc)
    }

    @Test func isTheSecondHighestPeakOfTheLastTwoYears() {
        let peaks = (1...10).map { WorkoutPeak(day: d(-$0 * 10), bpm: 170 + Double($0)) } + [WorkoutPeak(day: d(-800), bpm: 199)]
        let estimate = engine().maxHeartRate(asOf: today, workoutPeaks: peaks)
        #expect(estimate == MaxHeartRateEstimate(value: 179, origin: .workouts(count: 10)))
    }

    @Test func theRankGrowsWithTheNumberOfPeaks() {
        // 100 peaks: k = 2 + 100 / 50 = 4, so three outliers can't lift it.
        let peaks = (0..<97).map { WorkoutPeak(day: d(-$0), bpm: 170) } + (0..<3).map { WorkoutPeak(day: d(-$0), bpm: 205) }
        #expect(engine().maxHeartRate(asOf: today, workoutPeaks: peaks).value == 170)
    }

    @Test func daysBeforeTheFirstEstimateUseIt() {
        let peaks = (0..<8).map { WorkoutPeak(day: d(-$0), bpm: 180 - Double($0)) }
        // Before the eighth peak the window is too small: the first valid estimate (as of today) bridges.
        #expect(engine().maxHeartRate(asOf: d(-30), workoutPeaks: peaks) == MaxHeartRateEstimate(value: 179, origin: .workouts(count: 8)))
    }

    @Test func aLongBreakKeepsTheLastEstimate() {
        let old = (0..<10).map { WorkoutPeak(day: d(-1000 - $0), bpm: 185) }
        let estimate = engine().maxHeartRate(asOf: today, workoutPeaks: old)
        #expect(estimate == MaxHeartRateEstimate(value: 185, origin: .workouts(count: 10)))
    }

    @Test func peaksOfAnotherPhaseDoNotCount() {
        let phase = MedicationPhase(kind: .betaBlocker, start: d(-20), maxHeartRateSource: .workouts)
        let before = (21...40).map { WorkoutPeak(day: d(-$0), bpm: 185) }
        let during = (0..<8).map { WorkoutPeak(day: d(-$0), bpm: 150) }
        let engine = engine([phase])

        #expect(engine.maxHeartRate(asOf: today, workoutPeaks: before + during).value == 150)
        #expect(engine.maxHeartRate(asOf: d(-25), workoutPeaks: before + during).value == 185)
    }

    @Test func aLatePeakMakesExactlyTheDaysWhoseEstimateMovesStale() {
        let peaks = (0..<10).map { WorkoutPeak(day: d(-100 - $0), bpm: 170) }
        let engine = engine()
        let used = Dictionary(uniqueKeysWithValues: (-120 ... 0).map { (d($0), engine.maxHeartRate(asOf: d($0), workoutPeaks: peaks).value) })
        #expect(engine.staleMaxHeartRateDays(used: used, peaks: peaks).isEmpty)

        // Two hard sessions 50 and 40 days ago: from the second one on, the second-highest peak is 182.
        let late = peaks + [WorkoutPeak(day: d(-50), bpm: 185), WorkoutPeak(day: d(-40), bpm: 182)]
        let stale = engine.staleMaxHeartRateDays(used: used, peaks: late)

        #expect(stale == Set((-40 ... 0).map(d)))
    }

    @Test func peaksFromOneSamplePerMinuteCountNothing() {
        let start = Fixtures.date("2026-11-20T08:00:00Z")
        let workout = Workout(ref: SourceRef(source: .appleWatch, recordID: "w"), activityName: "Laufen", start: start, end: start.addingTimeInterval(1800))
        let perMinute = (0..<30).map { minute in
            HeartRateSample(ref: SourceRef(source: .appleWatch, recordID: "h\(minute)"), timestamp: start.addingTimeInterval(Double(minute) * 60), bpm: 170, context: .workout)
        }
        let result = engine().compute(day: today, workouts: [workout], heartRates: perMinute, overrides: [], bounds: HeartRateBounds(max: 190, resting: 55))

        #expect(result.workouts[0].exertion.peak == nil)
        #expect(result.workouts[0].exertion.maxHeartRate == 170)
        #expect(engine().workoutPeaks(result).isEmpty)
    }

    @Test func aTrainingsOwnPeakCountsForItsDay() {
        let start = Fixtures.date("2026-11-20T08:00:00Z")
        let workout = Workout(ref: SourceRef(source: .appleWatch, recordID: "w"), activityName: "Laufen", start: start, end: start.addingTimeInterval(1800))
        let fine = (0..<360).map { step in
            HeartRateSample(ref: SourceRef(source: .appleWatch, recordID: "h\(step)"), timestamp: start.addingTimeInterval(Double(step) * 5), bpm: 150 + Double(step) / 10, context: .workout)
        }
        var seen: [WorkoutPeak] = []
        let result = engine().compute(day: today, workouts: [workout], heartRates: fine, overrides: []) { dayPeaks in
            seen = dayPeaks
            return HeartRateBounds(max: 190, resting: 55)
        }

        #expect(seen.count == 1)
        #expect(seen.first?.bpm == result.workouts[0].exertion.peak)
        #expect(result.workouts[0].training.peakHeartRate == result.workouts[0].exertion.peak)
    }
}
