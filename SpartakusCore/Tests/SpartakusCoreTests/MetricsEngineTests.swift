import Foundation
import Testing
@testable import SpartakusCore

@Suite("Metrics engine")
struct MetricsEngineTests {
    let engine = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.utc)
    let day = LocalDate(year: 2026, month: 11, day: 20)
    let bounds = HeartRateBounds(max: 185, resting: 50)

    func samples(_ source: DataSource, from iso: String, minutes: Int, every step: TimeInterval, bpm: Double, prefix: String) -> [HeartRateSample] {
        let start = Fixtures.date(iso)
        return (0..<Int(Double(minutes) * 60 / step)).map {
            HeartRateSample(ref: SourceRef(source: source, recordID: "\(prefix)\($0)"), timestamp: start.addingTimeInterval(Double($0) * step), bpm: bpm)
        }
    }

    @Test func sameRideFromThreeSourcesCountsOnce() {
        let watch = Fixtures.workout(.appleWatch, "w", "cycling", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")
        let garmin = Fixtures.workout(.garminViaHealthKit, "g", "cycling", "2026-11-20T08:00:30Z", "2026-11-20T09:00:00Z")
        let oura = Fixtures.workout(.ouraAPI, "o", "cycling", "2026-11-20T08:03:00Z", "2026-11-20T08:58:00Z")
        let watchHR = samples(.appleWatch, from: "2026-11-20T08:00:00Z", minutes: 60, every: 5, bpm: 140, prefix: "w")
        let garminHR = samples(.garminViaHealthKit, from: "2026-11-20T08:00:00Z", minutes: 60, every: 1, bpm: 140, prefix: "g")
        let ouraHR = samples(.ouraAPI, from: "2026-11-20T08:00:00Z", minutes: 60, every: 300, bpm: 140, prefix: "o")

        let single = engine.compute(day: day, workouts: [watch], heartRates: watchHR, overrides: [], bounds: bounds)
        let triple = engine.compute(day: day, workouts: [watch, garmin, oura], heartRates: watchHR + garminHR + ouraHR, overrides: [], bounds: bounds)

        #expect(triple.workouts.count == 1)
        #expect(triple.workouts[0].cluster.members.count == 3)
        #expect(abs(triple.exertion.trimp - single.exertion.trimp) < 0.5)
        #expect(abs(triple.workouts[0].exertion.trimp - single.workouts[0].exertion.trimp) < 0.5)
    }

    @Test func splitWorkoutKeepsHeartRateCountedOnce() {
        let watch = Fixtures.workout(.appleWatch, "w", "running", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")
        let oura = Fixtures.workout(.ouraAPI, "o", "running", "2026-11-20T08:01:00Z", "2026-11-20T09:00:00Z")
        let hr = samples(.appleWatch, from: "2026-11-20T08:00:00Z", minutes: 60, every: 5, bpm: 150, prefix: "w")
            + samples(.ouraAPI, from: "2026-11-20T08:00:00Z", minutes: 60, every: 300, bpm: 150, prefix: "o")

        let merged = engine.compute(day: day, workouts: [watch, oura], heartRates: hr, overrides: [], bounds: bounds)
        let split = engine.compute(day: day, workouts: [watch, oura], heartRates: hr, overrides: [.detach(member: oura.ref, from: [watch.ref])], bounds: bounds)

        #expect(merged.workouts.count == 1)
        #expect(split.workouts.count == 2)
        #expect(abs(split.exertion.trimp - merged.exertion.trimp) < 0.001)
    }

    @Test func lateStartedPrimaryRecordingStillCountsTheWholeWorkout() {
        let garmin = Fixtures.workout(.garminViaHealthKit, "g", "cycling", "2026-11-20T15:21:00Z", "2026-11-20T16:05:00Z")
        let lateWatch = Fixtures.workout(.appleWatch, "w", "cycling", "2026-11-20T15:43:00Z", "2026-11-20T16:06:00Z")
        let hr = samples(.garminViaHealthKit, from: "2026-11-20T15:21:00Z", minutes: 44, every: 5, bpm: 145, prefix: "g")
            + samples(.appleWatch, from: "2026-11-20T15:43:00Z", minutes: 23, every: 5, bpm: 145, prefix: "w")

        let both = engine.compute(day: day, workouts: [garmin, lateWatch], heartRates: hr, overrides: [], bounds: bounds)
        let garminOnly = engine.compute(day: day, workouts: [garmin], heartRates: hr, overrides: [], bounds: bounds)

        #expect(both.workouts.count == 1)
        #expect(both.workouts[0].cluster.primary.source == .appleWatch)
        #expect(both.workouts[0].exertion.trimp >= garminOnly.workouts[0].exertion.trimp)
        #expect(abs(both.exertion.trimp - garminOnly.exertion.trimp) < 0.5)
    }

    @Test func workoutsBelongToTheDayTheyStartIn() {
        let lateRide = Fixtures.workout(.appleWatch, "w", "cycling", "2026-11-20T23:30:00Z", "2026-11-21T00:30:00Z")

        let today = engine.compute(day: day, workouts: [lateRide], heartRates: [], overrides: [], bounds: bounds)
        let tomorrow = engine.compute(day: day.adding(days: 1), workouts: [lateRide], heartRates: [], overrides: [], bounds: bounds)

        #expect(today.workouts.count == 1)
        #expect(tomorrow.workouts.isEmpty)
    }

    @Test func dashboardCombinesRecoveryLoadAndTarget() throws {
        let nights = (0...30).map { Fixtures.night(.ouraAPI, day.adding(days: -$0).description, hrv: 50 + Double($0 % 4), lowestHR: 50 + Double($0 % 3)) }
        let loads = (1...40).map { DailyLoad(day: day.adding(days: -$0), trimp: 120) }

        let dashboard = engine.dashboard(day: day, workouts: [], heartRates: [], overrides: [], nights: nights, loads: loads)

        #expect(dashboard.recovery.score != nil)
        #expect(dashboard.night?.recovery.ref.source == .ouraAPI)
        // 120 TRIMP the day before raise the need above the 8 h base, so 8 h asleep is a bit short.
        let need = try #require(dashboard.sleep?.need)
        #expect(need.exertionHours > 0.15)
        #expect(abs(dashboard.sleepPerformance! - 100 * 8 / need.totalHours) < 1e-9)
        #expect(dashboard.recovery.score?.sleepNeedHours == need.totalHours)
        #expect(dashboard.load?.trimp == 0)
        #expect(dashboard.bounds.resting == 51)
        #expect((dashboard.target?.range.lowerBound ?? 0) > 0)
    }

    // MARK: Target

    private func nights(tonight hrv: Double = 51, lowestHR: Double = 51) -> [NightlyRecovery] {
        [Fixtures.night(.ouraAPI, day.description, hrv: hrv, lowestHR: lowestHR)]
            + (1...40).map { Fixtures.night(.ouraAPI, day.adding(days: -$0).description, hrv: 50 + Double($0 % 4), lowestHR: 50 + Double($0 % 3)) }
    }

    private func target(engine: MetricsEngine? = nil, nights: [NightlyRecovery]? = nil, loadDays: Int = 40,
                        workouts: [Workout] = [], heartRates: [HeartRateSample] = []) throws -> ExertionTarget {
        let loads = (1...loadDays).map { DailyLoad(day: day.adding(days: -$0), trimp: 120) }
        return try #require((engine ?? self.engine).dashboard(day: day, workouts: workouts, heartRates: heartRates, overrides: [],
                                                             nights: nights ?? self.nights(), loads: loads).target)
    }

    @Test func theTargetStartsFromYesterdaysFitness() throws {
        let target = try target()
        let ctl = TrainingLoadCalculator().series((1...40).map { DailyLoad(day: day.adding(days: -$0), trimp: 120) }, through: day)
            .last { $0.day < day }!.ctl

        #expect(abs(try #require(target.usualExertion) - ExertionScale().exertion(fromTRIMP: ctl)) < 1e-9)
    }

    @Test(arguments: [(19, false), (20, true)])
    func theFitnessCountsFromThreeWeeksOfHistory(loadDays: Int, personal: Bool) throws {
        let dashboard = engine.dashboard(day: day, workouts: [], heartRates: [], overrides: [], nights: nights(),
                                         loads: (1...loadDays).map { DailyLoad(day: day.adding(days: -$0), trimp: 120) })
        let target = try #require(dashboard.target)
        let fixed = TargetExertionAdvisor(calculator: ExertionCalculator(bounds: bounds))
            .target(recovery: dashboard.recovery.score?.value, usualRecovery: nil, fitness: nil, acwr: nil, currentExertion: 0)

        #expect((target.usualExertion != nil) == personal)
        #expect((target.range == fixed.range) == !personal)
    }

    @Test func tooFewScoredDaysTakeTheDefaultUsualTagesform() throws {
        // 20 nights back: only the six days before have the 14 nights a score needs.
        let loads = (1...40).map { DailyLoad(day: day.adding(days: -$0), trimp: 120) }
        let dashboard = engine.dashboard(day: day, workouts: [], heartRates: [], overrides: [], nights: Array(nights().prefix(21)), loads: loads)
        let yesterday = try #require(TrainingLoadCalculator().series(loads, through: day).last { $0.day < day })
        let expected = TargetExertionAdvisor(calculator: ExertionCalculator(bounds: bounds)).target(
            recovery: try #require(dashboard.recovery.score?.value), usualRecovery: TargetExertionAdvisor.defaultUsualRecovery,
            fitness: yesterday.ctl, acwr: yesterday.acwrBand, currentExertion: 0)

        #expect(try #require(dashboard.target).range == expected.range)
    }

    @Test func todaysTrainingDoesNotTurnTheACWRHigh() throws {
        let ride = Fixtures.workout(.appleWatch, "w", "cycling", "2026-11-20T06:00:00Z", "2026-11-20T12:00:00Z")
        let hr = samples(.appleWatch, from: "2026-11-20T06:00:00Z", minutes: 360, every: 5, bpm: 175, prefix: "w")
        let loads = (1...40).map { DailyLoad(day: day.adding(days: -$0), trimp: 120) }
        let dashboard = engine.dashboard(day: day, workouts: [ride], heartRates: hr, overrides: [], nights: nights(), loads: loads)

        #expect(dashboard.load?.acwrBand == .high)
        #expect(try #require(dashboard.target).range == target().range)
    }

    @Test func aPoorNightLowersTheTarget() throws {
        let usual = try target(), poor = try target(nights: nights(tonight: 30, lowestHR: 60))

        #expect(poor.range.upperBound < usual.range.upperBound)
    }

    @Test func todaysTrainingDoesNotMoveTheTarget() throws {
        let ride = Fixtures.workout(.appleWatch, "w", "cycling", "2026-11-20T08:00:00Z", "2026-11-20T10:00:00Z")
        let hr = samples(.appleWatch, from: "2026-11-20T08:00:00Z", minutes: 120, every: 5, bpm: 150, prefix: "w")

        #expect(try target(workouts: [ride], heartRates: hr).range == target().range)
    }

    @Test func theCourseComesFromTheSettings() throws {
        var settings = MetricsSettings()
        settings.course = .pause
        let pause = try target(engine: MetricsEngine(settings: settings, timeZone: Fixtures.utc))

        #expect(pause.intent == .recover)
        #expect(pause.range.upperBound < (try target()).range.lowerBound)
    }
}
