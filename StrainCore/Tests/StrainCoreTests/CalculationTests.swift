import Foundation
import Testing
@testable import StrainCore

@Suite("Strain")
struct StrainTests {
    let bounds = HeartRateBounds(max: 190, resting: 50)

    func minutes(from iso: String, count: Int, step: TimeInterval = 60, bpm: Double) -> [HeartRateMinute] {
        let start = Fixtures.date(iso)
        return (0..<count).map { HeartRateMinute(start: start.addingTimeInterval(Double($0) * step), bpm: bpm, source: .appleWatch, isWorkout: false) }
    }

    @Test func scaleRunsToAHundredAndGetsHarderToClimb() {
        let scale = StrainScale()

        #expect(abs(scale.strain(fromTRIMP: 250) - 600.0 / 7) < 0.001)
        #expect(scale.strain(fromTRIMP: 0) == 0)
        #expect(scale.strain(fromTRIMP: 2000) < 100)
        #expect(scale.strain(fromTRIMP: 100) > 2 * (scale.strain(fromTRIMP: 300) - scale.strain(fromTRIMP: 200)))
        #expect(scale.strain(fromTRIMP: 100) < scale.strain(fromTRIMP: 101))
        #expect(abs(scale.trimp(forStrain: scale.strain(fromTRIMP: 123)) - 123) < 0.001)
    }

    @Test func maxHeartRateDefaultsToTanakaVariantAndCanBeOverridden() {
        #expect(UserProfile(age: 40).maxHeartRate == 180)
        #expect(UserProfile(age: 40, maxHeartRateOverride: 191).maxHeartRate == 191)
        #expect(UserProfile(restingHeartRateOverride: 44).heartRateBounds(baselineResting: 52).resting == 44)
        #expect(UserProfile().heartRateBounds(baselineResting: 52).resting == 52)
    }

    @Test func banisterTRIMPForOneHourAtHalfReserve() {
        let calculator = StrainCalculator(bounds: bounds, sex: .male)
        let hour = minutes(from: "2026-11-20T08:00:00Z", count: 60, bpm: 120)

        let result = calculator.trimp(hour, in: DateInterval(start: Fixtures.date("2026-11-20T08:00:00Z"), duration: 3600))

        #expect(abs(result.trimp - 60 * 0.5 * 0.64 * exp(1.92 * 0.5)) < 0.001)
        #expect(result.covered == 3600)
    }

    @Test func restingMinutesBelowFloorAddNothing() {
        let calculator = StrainCalculator(bounds: bounds)
        let day = minutes(from: "2026-11-20T00:00:00Z", count: 1440, bpm: 60)

        #expect(calculator.dayStrain(day, day: LocalDate(year: 2026, month: 11, day: 20), timeZone: Fixtures.utc).strain == 0)
    }

    @Test func sparseSamplesAreHeldButLongGapsAreCapped() {
        let calculator = StrainCalculator(bounds: bounds)
        let fiveMinute = minutes(from: "2026-11-20T08:00:00Z", count: 12, step: 300, bpm: 120)
        let twoHoursApart = minutes(from: "2026-11-20T08:00:00Z", count: 2, step: 7200, bpm: 120)
        let hour = DateInterval(start: Fixtures.date("2026-11-20T08:00:00Z"), duration: 3600)

        #expect(calculator.trimp(fiveMinute, in: hour).covered == 3600)
        #expect(calculator.trimp(twoHoursApart, in: DateInterval(start: hour.start, duration: 86_400)).covered == 1200)
    }

    @Test func dayBoundariesFollowTheGivenTimeZone() {
        let calculator = StrainCalculator(bounds: bounds)
        let lateEvening = minutes(from: "2026-11-20T23:15:00Z", count: 30, bpm: 150)
        let day = LocalDate(year: 2026, month: 11, day: 20)

        #expect(calculator.dayStrain(lateEvening, day: day, timeZone: Fixtures.utc).strain > 0)
        #expect(calculator.dayStrain(lateEvening, day: day, timeZone: Fixtures.berlin).strain == 0)
        #expect(calculator.dayStrain(lateEvening, day: day.adding(days: 1), timeZone: Fixtures.berlin).strain > 0)
    }

    @Test func workoutStrainOnlyCountsWorkoutWindowAndSplitsZones() {
        let calculator = StrainCalculator(bounds: bounds)
        let workout = Fixtures.workout(.appleWatch, "w", "running", "2026-11-20T08:00:00Z", "2026-11-20T08:30:00Z")
        let easy = minutes(from: "2026-11-20T07:45:00Z", count: 30, bpm: 120)
        let hard = minutes(from: "2026-11-20T08:15:00Z", count: 30, bpm: 175)

        let strain = calculator.workoutStrain(workout, minutes: easy + hard)

        #expect(strain.secondsInZone[2] == 900)
        #expect(strain.secondsInZone[5] == 900)
        #expect(strain.maxHeartRate == 175)
        #expect(strain.averageHeartRate == 147.5)
        #expect(strain.strain > 0 && strain.strain < 100)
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
}

@Suite("Target strain")
struct TargetStrainTests {
    let advisor = TargetStrainAdvisor(calculator: StrainCalculator(bounds: HeartRateBounds(max: 185, resting: 50)))

    @Test func greenRecoveryPushes() throws {
        let target = advisor.target(recovery: .green, acwr: .sweetSpot, currentStrain: 20)

        #expect(target.intent == .push)
        #expect(target.range == 65...85)
        guard case let .zoneSession(minutes, zone) = target.suggestion else { Issue.record("expected session"); return }
        #expect(minutes >= 10 && minutes % 5 == 0)
        #expect(zone == 2 || zone == 3)
    }

    @Test func redRecoveryRecovers() {
        let target = advisor.target(recovery: .red, acwr: .sweetSpot, currentStrain: 10)

        #expect(target.intent == .recover)
        #expect(target.range == 20...45)
        #expect(target.suggestion == .activeRecovery(minutes: 30))
    }

    @Test func highACWROverridesGreenRecovery() {
        let target = advisor.target(recovery: .green, acwr: .high, currentStrain: 40)

        #expect(target.intent == .recover)
        #expect(target.range == 30...50)
        #expect(target.suggestion == .rest)
    }

    @Test func cautionACWRDampensPush() {
        let target = advisor.target(recovery: .green, acwr: .caution, currentStrain: 0)

        #expect(target.intent == .maintain)
        #expect(target.range == 55...75)
    }

    @Test func lowACWRWithGreenAddsLoad() {
        #expect(advisor.target(recovery: .green, acwr: .low, currentStrain: 0).range == 70...90)
    }

    @Test func highACWROnARedDayAsksForLeast() {
        #expect(advisor.target(recovery: .red, acwr: .high, currentStrain: 0).range == 20...40)
    }

    @Test func withoutARecoveryScoreTheTargetIsModerate() {
        let target = advisor.target(recovery: nil, acwr: nil, currentStrain: 0)

        #expect(target.intent == .maintain)
        #expect(target.range == 40...55)
    }

    @Test func aValueShownAsTheUpperBoundIsStillWithinTheTarget() {
        let target = advisor.target(recovery: .red, acwr: nil, currentStrain: 0)

        #expect(!target.isExceeded(by: 45.9))
        #expect(target.isExceeded(by: 46))
    }

    @Test func reachedTargetSaysSo() {
        #expect(advisor.target(recovery: .yellow, acwr: nil, currentStrain: 62).suggestion == .targetReached)
    }

    @Test func smallGapNeedsShortZoneTwoSession() {
        guard case let .zoneSession(minutes, zone) = advisor.target(recovery: .yellow, acwr: nil, currentStrain: 43).suggestion else {
            Issue.record("expected session"); return
        }
        #expect(zone == 2)
        #expect(minutes < 90)
    }
}
