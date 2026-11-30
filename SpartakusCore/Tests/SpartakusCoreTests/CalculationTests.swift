import Foundation
import Testing
@testable import SpartakusCore

@Suite("Exertion")
struct ExertionTests {
    let bounds = HeartRateBounds(max: 190, resting: 50)

    func minutes(from iso: String, count: Int, step: TimeInterval = 60, bpm: Double) -> [HeartRateMinute] {
        let start = Fixtures.date(iso)
        return (0..<count).map { HeartRateMinute(start: start.addingTimeInterval(Double($0) * step), bpm: bpm, source: .appleWatch, isWorkout: false) }
    }

    @Test func scaleRunsToAHundredAndGetsHarderToClimb() {
        let scale = ExertionScale()

        #expect(abs(scale.exertion(fromTRIMP: 250) - 600.0 / 7) < 0.001)
        #expect(scale.exertion(fromTRIMP: 0) == 0)
        #expect(scale.exertion(fromTRIMP: 2000) < 100)
        #expect(scale.exertion(fromTRIMP: 100) > 2 * (scale.exertion(fromTRIMP: 300) - scale.exertion(fromTRIMP: 200)))
        #expect(scale.exertion(fromTRIMP: 100) < scale.exertion(fromTRIMP: 101))
        #expect(abs(scale.trimp(forExertion: scale.exertion(fromTRIMP: 123)) - 123) < 0.001)
    }

    @Test func maxHeartRateDefaultsToTanakaVariantAndCanBeOverridden() {
        #expect(UserProfile(age: 40).maxHeartRate == 180)
        #expect(UserProfile(age: 40, maxHeartRateOverride: 191).maxHeartRate == 191)
        #expect(UserProfile(restingHeartRateOverride: 44).heartRateBounds(baselineResting: 52).resting == 44)
        #expect(UserProfile().heartRateBounds(baselineResting: 52).resting == 52)
    }

    @Test func banisterTRIMPForOneHourAtHalfReserve() {
        let calculator = ExertionCalculator(bounds: bounds, sex: .male)
        let hour = minutes(from: "2026-11-20T08:00:00Z", count: 60, bpm: 120)

        let result = calculator.trimp(hour, in: DateInterval(start: Fixtures.date("2026-11-20T08:00:00Z"), duration: 3600))

        #expect(abs(result.trimp - 60 * 0.5 * 0.64 * exp(1.92 * 0.5)) < 0.001)
        #expect(result.covered == 3600)
    }

    @Test func restingMinutesBelowFloorAddNothing() {
        let calculator = ExertionCalculator(bounds: bounds)
        let day = minutes(from: "2026-11-20T00:00:00Z", count: 1440, bpm: 60)

        #expect(calculator.dayExertion(day, day: LocalDate(year: 2026, month: 11, day: 20), timeZone: Fixtures.utc).exertion == 0)
    }

    @Test func sparseSamplesAreHeldButLongGapsAreCapped() {
        let calculator = ExertionCalculator(bounds: bounds)
        let fiveMinute = minutes(from: "2026-11-20T08:00:00Z", count: 12, step: 300, bpm: 120)
        let twoHoursApart = minutes(from: "2026-11-20T08:00:00Z", count: 2, step: 7200, bpm: 120)
        let hour = DateInterval(start: Fixtures.date("2026-11-20T08:00:00Z"), duration: 3600)

        #expect(calculator.trimp(fiveMinute, in: hour).covered == 3600)
        #expect(calculator.trimp(twoHoursApart, in: DateInterval(start: hour.start, duration: 86_400)).covered == 1200)
    }

    @Test func dayBoundariesFollowTheGivenTimeZone() {
        let calculator = ExertionCalculator(bounds: bounds)
        let lateEvening = minutes(from: "2026-11-20T23:15:00Z", count: 30, bpm: 150)
        let day = LocalDate(year: 2026, month: 11, day: 20)

        #expect(calculator.dayExertion(lateEvening, day: day, timeZone: Fixtures.utc).exertion > 0)
        #expect(calculator.dayExertion(lateEvening, day: day, timeZone: Fixtures.berlin).exertion == 0)
        #expect(calculator.dayExertion(lateEvening, day: day.adding(days: 1), timeZone: Fixtures.berlin).exertion > 0)
    }

    @Test func workoutExertionOnlyCountsWorkoutWindowAndSplitsZones() {
        let calculator = ExertionCalculator(bounds: bounds)
        let workout = Fixtures.workout(.appleWatch, "w", "running", "2026-11-20T08:00:00Z", "2026-11-20T08:30:00Z")
        let easy = minutes(from: "2026-11-20T07:45:00Z", count: 30, bpm: 120)
        let hard = minutes(from: "2026-11-20T08:15:00Z", count: 30, bpm: 175)

        let exertion = calculator.workoutExertion(workout, minutes: easy + hard)

        #expect(exertion.secondsInZone[2] == 900)
        #expect(exertion.secondsInZone[5] == 900)
        #expect(exertion.maxHeartRate == 175)
        #expect(exertion.averageHeartRate == 147.5)
        #expect(exertion.exertion > 0 && exertion.exertion < 100)
    }

    @Test(arguments: [(90.0, 0), (95.0, 1), (114.0, 2), (133.0, 3), (152.0, 4), (171.0, 5), (190.0, 5)])
    func zonesFollowPercentOfMax(bpm: Double, zone: Int) {
        #expect(HeartRateZones(maxHeartRate: 190).zone(for: bpm) == zone)
    }
}

@Suite("Training load")
struct TrainingLoadTests {
    let calculator = TrainingLoadCalculator()
    let start = LocalDate(year: 2026, month: 1, day: 1)

    func loads(_ values: [Double]) -> [DailyLoad] {
        values.enumerated().map { DailyLoad(day: start.adding(days: $0.offset), trimp: $0.element) }
    }

    @Test func steadyLoadConvergesToEqualFitnessAndFatigue() throws {
        let last = try #require(calculator.series(loads(Array(repeating: 100, count: 300))).last)

        #expect(abs(last.ctl - 100) < 1)
        #expect(abs(last.atl - 100) < 0.01)
        #expect(abs(last.tsb) < 1)
        #expect(abs(try #require(last.acwr) - 1) < 0.01)
        #expect(last.acwrBand == .sweetSpot)
    }

    @Test func spikeAfterBaseRaisesFatigueAndACWR() throws {
        let last = try #require(calculator.series(loads(Array(repeating: 50, count: 60) + Array(repeating: 200, count: 7))).last)

        #expect(last.atl > last.ctl)
        #expect(last.tsb < 0)
        #expect(last.acwrBand == .high)
    }

    @Test func missingDaysCountAsRestAndSeriesExtendsToToday() {
        let series = calculator.series([DailyLoad(day: start, trimp: 100), DailyLoad(day: start.adding(days: 3), trimp: 100)], through: start.adding(days: 9))

        #expect(series.count == 10)
        #expect(series[1].trimp == 0)
        #expect(series[1].atl < series[0].atl)
    }

    @Test func acwrNeedsThreeWeeksOfHistory() {
        let series = calculator.series(loads(Array(repeating: 80, count: 25)))

        #expect(series[19].acwr == nil)
        #expect(series[20].acwr != nil)
    }

    @Test(arguments: [(0.79, ACWRBand.low), (0.8, .sweetSpot), (1.3, .sweetSpot), (1.31, .caution), (1.5, .caution), (1.51, .high)])
    func acwrBands(ratio: Double, band: ACWRBand) {
        #expect(ACWRBand(ratio: ratio) == band)
    }

    @Test func weeklyGoalSumsMondayToToday() {
        let monday = LocalDate(year: 2026, month: 11, day: 23)
        let points = calculator.series((-30...2).map { DailyLoad(day: monday.adding(days: $0), trimp: 100) })

        let goal = calculator.weeklyGoal(points, today: monday.adding(days: 2))

        #expect(goal.weekStart == monday)
        #expect(goal.load == 300)
        #expect(goal.target > 300)
    }

    @Test func weeklyGoalFollowsTheCourse() {
        let monday = LocalDate(year: 2026, month: 11, day: 23)
        let points = calculator.series((-60...0).map { DailyLoad(day: monday.adding(days: $0), trimp: 100) })
        let goal = { (course: Course) in calculator.weeklyGoal(points, today: monday, course: course).target }

        #expect(abs(goal(.build) - goal(.maintain) * 1.1) < 1e-9)
        #expect(abs(goal(.pause) - goal(.maintain) * 0.5) < 1e-9)
        #expect(goal(.maintain) > 300)
    }
}

@Suite("Target exertion")
struct TargetExertionTests {
    let advisor = TargetExertionAdvisor(calculator: ExertionCalculator(bounds: HeartRateBounds(max: 185, resting: 50)))
    /// A fitness whose Beanspruchung is 50.
    let fitness = ExertionScale().trimp(forExertion: 50)

    private func target(_ recovery: Double?, usual: Double? = 85, fitness: Double?? = nil, acwr: ACWRBand? = .sweetSpot,
                        course: Course = .maintain, current: Double = 0) -> ExertionTarget {
        advisor.target(recovery: recovery, usualRecovery: usual, fitness: fitness ?? self.fitness, acwr: acwr, course: course,
                       currentExertion: current)
    }

    @Test func theUsualTagesformTargetsTheUsualBeanspruchung() throws {
        let target = target(85)

        #expect(target.range == 43...57)
        #expect(target.intent == .maintain)
        #expect(abs(try #require(target.usualExertion) - 50) < 0.001)
    }

    @Test(arguments: [(10.0, 1.1), (0, 1), (-10, 0.8), (-20, 0.6), (-35, 0.3), (-50, 0.3), (40, 1.3)])
    func formFactor(difference: Double, factor: Double) {
        #expect(abs(TargetExertionAdvisor.formFactor(difference) - factor) < 1e-9)
    }

    @Test func theTargetFollowsTheTagesformWithoutSteps() {
        let middle = { (recovery: Double) in
            let range = self.target(recovery).range
            return (range.lowerBound + range.upperBound) / 2
        }

        #expect((0...1).contains(middle(70) - middle(69)))
        #expect(middle(95) > middle(72))
        #expect(middle(50) < middle(65))
    }

    @Test func theCourseScalesTheTarget() {
        let build = target(85, course: .build), maintain = target(85), pause = target(85, course: .pause)

        #expect(build.range.lowerBound > maintain.range.lowerBound)
        #expect(pause.range.upperBound < maintain.range.lowerBound)
        #expect(build.intent == .push)
        #expect(pause.intent == .recover)
    }

    @Test func buildingSuggestsASession() throws {
        let target = target(85, course: .build, current: 20)

        guard case let .zoneSession(minutes, zone) = target.suggestion else { Issue.record("expected session"); return }
        #expect(minutes >= 10 && minutes % 5 == 0)
        #expect(zone == 2 || zone == 3)
    }

    @Test func aRedDayRecoversWhateverTheCourse() {
        let target = target(50, course: .build, current: 0)

        #expect(target.intent == .recover)
        #expect(target.suggestion == .activeRecovery(minutes: 30))
    }

    @Test func highACWRBrakesToTheBreak() {
        let target = target(85, acwr: .high, course: .build, current: 40)

        #expect(target.intent == .recover)
        #expect(target.range == self.target(85, course: .pause).range)
        #expect(target.suggestion == .rest)
    }

    @Test func highACWRDuringABreakStaysABreak() {
        #expect(target(85, acwr: .high, course: .pause).range == target(85, course: .pause).range)
    }

    @Test func withoutATagesformTheFitnessCountsAsItIs() {
        #expect(target(nil).range == target(85).range)
    }

    @Test func theTargetStaysOnTheScale() {
        let target = target(100, fitness: .some(ExertionScale().trimp(forExertion: 99)), course: .build)

        #expect(target.range.upperBound == ExertionScale.maximum)
        #expect(target.range.lowerBound < target.range.upperBound)
    }

    @Test(arguments: [ACWRBand.caution, .low, nil])
    func otherACWRBandsNoLongerShift(band: ACWRBand?) {
        #expect(target(80, acwr: band).range == target(80).range)
    }

    @Test(arguments: [0.0, 5])
    func aSmallFitnessStillAsksForSomething(fitness: Double) {
        let target = target(65, fitness: .some(fitness), current: 0)

        #expect(target.range.lowerBound > 0)
        #expect(target.range == self.target(65, fitness: .some(TargetExertionAdvisor.minimumFitness)).range)
        #expect(target.suggestion != .targetReached)
    }

    @Test func withoutAUsualTagesformTheDefaultCounts() {
        #expect(target(80, usual: nil).range == target(80, usual: TargetExertionAdvisor.defaultUsualRecovery).range)
    }

    @Test(arguments: [(80.0, 65.0...85.0), (65, 50...65), (50, 20...45)])
    func aShortHistoryKeepsTheFixedRanges(recovery: Double, range: ClosedRange<Double>) {
        let target = target(recovery, fitness: .some(nil))

        #expect(target.range == range)
        #expect(target.usualExertion == nil)
    }

    @Test func aShortHistoryWithoutAScoreIsModerate() {
        let target = target(nil, fitness: .some(nil), acwr: nil)

        #expect(target.intent == .maintain)
        #expect(target.range == 40...55)
    }

    @Test func aShortHistoryStillFollowsTheCourse() {
        #expect(target(80, fitness: .some(nil), course: .pause).range.upperBound < 65)
    }

    @Test func aValueShownAsTheUpperBoundIsStillWithinTheTarget() {
        let target = target(50, fitness: .some(nil), acwr: nil)

        #expect(!target.isExceeded(by: 45.9))
        #expect(target.isExceeded(by: 46))
    }

    @Test func reachedTargetSaysSo() {
        #expect(target(65, fitness: .some(nil), acwr: nil, current: 62).suggestion == .targetReached)
    }

    @Test func theCourseIsSyncedWithTheSettingsAndOlderOnesHold() throws {
        var settings = MetricsSettings()
        settings.course = .pause
        #expect(try JSONDecoder().decode(MetricsSettings.self, from: JSONEncoder().encode(settings)).course == .pause)

        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        json["course"] = nil
        #expect(try JSONDecoder().decode(MetricsSettings.self, from: JSONSerialization.data(withJSONObject: json)).course == .maintain)
        json["course"] = "sabbatical"
        let unknown = try JSONDecoder().decode(MetricsSettings.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(unknown.course == .maintain)
        #expect(unknown.medication == settings.medication)
    }

    @Test func smallGapNeedsShortZoneTwoSession() {
        guard case let .zoneSession(minutes, zone) = target(65, fitness: .some(nil), acwr: nil, current: 43).suggestion else {
            Issue.record("expected session"); return
        }
        #expect(zone == 2)
        #expect(minutes < 90)
    }
}
