import Foundation
import Testing
@testable import StrainCore

@Suite("Sleep need, debt, regularity, bedtime, lowest heart rate")
struct SleepTests {
    let utc = Fixtures.utc
    /// A Thursday.
    let day = LocalDate(year: 2026, month: 11, day: 26)

    func d(_ offset: Int) -> LocalDate { day.adding(days: offset) }

    /// A night ending on `d(offset)`. Times are minutes on the `SleepClock` axis (since noon the day before):
    /// 690 = 23:30, 1140 = 07:00.
    func night(_ offset: Int, start: Double = 690, end: Double = 1140, asleepMinutes: Double? = nil, inBedMinutes: Double? = nil,
               hrv: Double = 50, lowestHR: Double = 50, source: DataSource = .ouraAPI) -> NightlyRecovery {
        let key = d(offset)
        let noon = key.adding(days: -1).startDate(in: utc).addingTimeInterval(12 * 3600)
        return NightlyRecovery(
            ref: SourceRef(source: source, recordID: "\(source.rawValue)-\(key)"), night: key,
            sleepStart: noon.addingTimeInterval(start * 60), sleepEnd: noon.addingTimeInterval(end * 60),
            sleepDuration: (asleepMinutes ?? end - start) * 60, timeInBed: inBedMinutes.map { $0 * 60 },
            hrv: hrv, lowestHeartRate: lowestHR
        )
    }

    /// A night that slept exactly `minutes`, the rest of the fields fixed.
    func slept(_ offset: Int, _ minutes: Double) -> NightlyRecovery {
        night(offset, start: 1140 - minutes, end: 1140)
    }

    func resolved(_ nights: [NightlyRecovery]) -> [ResolvedNight] { NightlyRecoveryResolver().resolve(nights) }

    // MARK: Need and debt

    @Test func needIsBasePlusStrainOfTheDayBeforePlusFifthOfTheDebt() {
        // One night 40 min short of a 7:45 h base, then strain 14.2 on the day before the night in question.
        let nights = resolved([slept(-1, 465 - 40)])
        let calculator = SleepNeedCalculator(baseHours: 7.75, nights: nights, strains: [d(-1): 14.2])

        let need = calculator.need(for: d(0))

        #expect(need.baseHours == 7.75)
        #expect(abs(need.strainHours * 60 - 14.2 * 0.85) < 1e-9)
        #expect(abs(need.debtBeforeHours * 60 - 40) < 1e-9)
        #expect(abs(need.paybackHours * 60 - 8) < 1e-9)
        #expect(abs(need.totalHours - (7.75 + 14.2 * 0.85 / 60 + 8.0 / 60)) < 1e-9)
        #expect(need.previousDayStrain == 14.2)
    }

    @Test func debtIsARunningSumFlooredAtZeroOverFourteenNights() {
        // Deficits from the mockup: the debt ends at 1:43 h.
        let deficits: [Double] = [-10, 25, -30, 15, 20, 5, 10, 10, -40, -20, 19, 15, 6, 63]
        let nights = resolved(deficits.enumerated().map { index, deficit in slept(index - 13, 480 - deficit) })
        let calculator = SleepNeedCalculator(baseHours: 8, nights: nights, strains: [:])

        let series = calculator.debtSeries(through: day)

        #expect(series.count == 14)
        #expect(series.first?.night == d(-13))
        #expect(abs(series[0].debtHours) < 1e-9)
        #expect(abs(series[2].debtHours) < 1e-9)
        #expect(abs(calculator.debt(after: day) * 60 - 103) < 1e-6)
        #expect(series.map { ($0.deficitHours ?? 0) * 60 }.enumerated().allSatisfy { abs($0.element - deficits[$0.offset]) < 1e-6 })
    }

    @Test func nightsOutsideTheWindowAndMissingNightsAddNothing() {
        let nights = resolved([slept(-14, 300), slept(-2, 420)])
        let calculator = SleepNeedCalculator(baseHours: 8, nights: nights, strains: [:])

        #expect(abs(calculator.debt(after: day) - 1) < 1e-9)
        #expect(calculator.debtSeries(through: day).filter { $0.deficitHours != nil }.count == 1)
        // The night 14 nights before still counted for the night before.
        #expect(abs(calculator.debt(after: d(-1)) - 4) < 1e-9)
    }

    @Test func sleepingMoreThanRequiredPaysDebtBack() {
        let nights = resolved([slept(-1, 360), slept(0, 600)])
        let calculator = SleepNeedCalculator(baseHours: 8, nights: nights, strains: [:])

        #expect(abs(calculator.debt(after: d(-1)) - 2) < 1e-9)
        #expect(calculator.debt(after: day) == 0)
    }

    @Test func paybackIsCappedSoABigDebtTakesSeveralNights() {
        // About an hour short every night for 14 nights: ~14 h debt. Paying back a fifth would mean 11 h in bed.
        let nights = resolved((-13 ... 0).map { slept($0, 420) })
        let calculator = SleepNeedCalculator(baseHours: 8, nights: nights, strains: [:])

        let need = calculator.need(for: d(1))

        #expect(abs(need.debtBeforeHours - 14) < 1e-9)
        #expect(need.paybackHours == 0.75)
        #expect(need.totalHours == 8.75)
    }

    @Test func bedtimeStaysNearTheUsualTimeWithABigDebt() throws {
        // The case from the phone: usually asleep 23:30, up 06:11, 14 h debt. The full need would mean 18:23.
        let history = (-14 ... 0).map { night($0, start: 690, end: 1091) }
        let nights = resolved(history)
        let engine = MetricsEngine(settings: MetricsSettings(), timeZone: utc)
        let needs = engine.sleepNeeds(nights: nights, strains: [day: 16.7])
        let plan = try #require(BedtimeAdvisor(timeZone: utc).plan(for: d(1), need: needs.need(for: d(1)), nights: nights))

        #expect(plan.need.totalHours < 9.1)
        #expect(plan.isLimited)
        #expect(SleepClock.minutes(plan.bedtime, night: d(1), timeZone: utc) == 690 - 12 - 30)
    }

    @Test func fullNeedIncludingPaybackHalvesTheDebtInFourNights() {
        // 2 h debt; each night with the full need pays back a fifth: 0.8³ > ½ ≥ 0.8⁴.
        let calculator = SleepNeedCalculator(baseHours: 8, nights: resolved([slept(0, 360)]), strains: [:])

        #expect(calculator.nightsToHalveDebt(after: day) == 4)
        #expect(SleepNeedCalculator(baseHours: 8, nights: resolved([slept(0, 480)]), strains: [:]).nightsToHalveDebt(after: day) == nil)
    }

    // MARK: Recovery

    @Test func recoveryComparesSleepWithTheDynamicNeedOfThatNight() throws {
        // Exactly 8 h every night: no debt, so only the strain changes the need.
        let history = (-30 ... -1).map { night($0, start: 660, hrv: 50 + Double(abs($0) % 4), lowestHR: 50 + Double(abs($0) % 3)) }
        let nights = resolved(history + [night(0, start: 660)])
        let engine = MetricsEngine(settings: MetricsSettings(), timeZone: utc)

        let rested = try #require(engine.recovery(for: day, nights: nights).score)
        let strained = try #require(engine.recovery(for: day, nights: nights, strains: [d(-1): 18]).score)

        #expect(rested.sleepNeedHours == 8)
        #expect(abs(strained.sleepNeedHours - (8 + 18 * 0.85 / 60)) < 1e-9)
        #expect(abs(strained.sleepDeltaHours - (8 - strained.sleepNeedHours)) < 1e-9)
        #expect(strained.value < rested.value)
    }

    @Test func breakdownSplitsPointsAroundFiftyInProportionToWeightedZ() {
        var score = RecoveryScore(value: 0, zone: .yellow, hrvZ: 1.2, restingHeartRateZ: 0.3, sleepZ: -0.9, temperaturePenalty: 0)
        let combined = (1.2 * 0.5 + 0.3 * 0.3 - 0.9 * 0.2) / 1.0
        score.value = 100 * 0.5 * (1 + erf(1.5 * combined / 2.squareRoot()))

        let breakdown = score.breakdown

        #expect(breakdown.total == Int(score.value.rounded()))
        #expect(breakdown.parts.map(\.points).reduce(0, +) == breakdown.total - 50)
        #expect(breakdown.parts.map(\.component) == [.hrv, .restingHeartRate, .sleep])
        let hrv = breakdown.part(.hrv)!.exactPoints, sleep = breakdown.part(.sleep)!.exactPoints
        #expect(abs(hrv / sleep - (1.2 * 0.5) / (-0.9 * 0.2)) < 1e-9)
        #expect(abs(breakdown.parts.map(\.exactPoints).reduce(0, +) - (score.value - 50)) < 1e-9)
    }

    @Test func breakdownShowsTheTemperaturePenaltyAndStaysStableAroundFifty() {
        var hot = RecoveryScore(value: 0, zone: .red, hrvZ: 0.4, restingHeartRateZ: 0.4, sleepZ: 0.4, temperaturePenalty: 1.0)
        hot.value = 100 * 0.5 * (1 + erf(1.5 * (0.4 - 1.0) / 2.squareRoot()))
        let parts = hot.breakdown.parts
        #expect(parts.last?.component == .temperature)
        #expect(parts.last!.points < 0)
        #expect(parts.map(\.points).reduce(0, +) == hot.breakdown.total - 50)

        // HRV and sleep cancel out exactly: the split uses the slope at 50 instead of dividing by zero.
        let even = RecoveryScore(value: 50, zone: .yellow, hrvZ: 0.4, restingHeartRateZ: nil, sleepZ: -1.0, temperaturePenalty: 0,
                                 weights: ComponentWeights(hrv: 0.5, restingHeartRate: 0.3, sleep: 0.2))
        let split = even.breakdown
        #expect(split.parts.count == 2)
        #expect(split.parts.map(\.points).reduce(0, +) == 0)
        #expect(split.part(.hrv)!.exactPoints > 0)
        #expect(abs(split.part(.hrv)!.exactPoints + split.part(.sleep)!.exactPoints) < 1e-9)
    }

    // MARK: Regularity

    @Test func regularityComparesWithMediansOfTheNightsBeforeAcrossMidnight() throws {
        // Usually 23:14–06:52 (one night after midnight), last night 23:48.
        let starts: [Double] = [674, 680, 670, 700, 735, 674, 660, 690, 674, 674, 690, 674, 674, 674]
        let history = starts.enumerated().map { night($0.offset - 14, start: $0.element, end: 1132) }
        let nights = resolved(history + [night(0, start: 708, end: 1132)])

        let regularity = try #require(SleepRegularityCalculator(timeZone: utc).regularity(of: day, nights: nights))

        #expect(regularity.medianStartMinutes == 674)
        #expect(regularity.startDeltaMinutes == 34)
        #expect(regularity.endDeltaMinutes == 0)
        #expect(regularity.history.count == 14)
        #expect(regularity.history.last?.night == day)
        #expect(SleepClock.minutes(regularity.start, night: day, timeZone: utc) == 708)
        #expect(SleepClock.date(minutes: 750, night: day, timeZone: utc) == day.startDate(in: utc).addingTimeInterval(30 * 60))
    }

    @Test func regularityNeedsSomeNightsBefore() {
        let nights = resolved([night(-1), night(0)])
        #expect(SleepRegularityCalculator(timeZone: utc).regularity(of: day, nights: nights) == nil)
    }

    // MARK: Bedtime

    @Test func bedtimeIsLearnedWakeTimeMinusNeedMinusLatency() throws {
        // Workdays wake at 06:50, weekends at 08:30; 20 min in bed awake each night.
        let history = (-28 ... 0).map { offset -> NightlyRecovery in
            let weekend = BedtimeAdvisor(timeZone: utc).isWeekend(d(offset))
            let end: Double = weekend ? 1230 : 1130
            return night(offset, start: 690, end: end, asleepMinutes: end - 690 - 20, inBedMinutes: end - 690)
        }
        let advisor = BedtimeAdvisor(timeZone: utc)
        let need = SleepNeed(night: d(1), baseHours: 7.75, strainHours: 5.0 / 60, paybackHours: 21.0 / 60, debtBeforeHours: 1.75, previousDayStrain: 6.4)

        // Friday morning: a workday.
        let plan = try #require(advisor.plan(for: d(1), need: need, nights: resolved(history)))
        #expect(!plan.isWeekend)
        #expect(plan.wake == d(1).startDate(in: utc).addingTimeInterval((6 * 60 + 50) * 60))
        #expect(plan.latencyMinutes == 20)
        #expect(plan.idealBedtime == plan.wake.addingTimeInterval(-(need.totalHours * 3600 + 20 * 60)))
        #expect(plan.learnedNights == 14)
        // Ideal 22:19, but usually in bed at 23:10: at most 30 min earlier.
        #expect(plan.usualBedtime == d(0).startDate(in: utc).addingTimeInterval((23 * 60 + 10) * 60))
        #expect(plan.bedtime == plan.usualBedtime!.addingTimeInterval(-30 * 60))
        #expect(plan.isLimited)
        #expect(abs(plan.plannedSleepHours - (8 + 10.0 / 60 - 20.0 / 60)) < 1e-9)

        // Saturday morning: weekend wake time.
        let saturday = try #require(advisor.plan(for: d(2), need: need, nights: resolved(history)))
        #expect(saturday.isWeekend)
        #expect(saturday.wake == d(2).startDate(in: utc).addingTimeInterval((8 * 60 + 30) * 60))
        // Ideal 23:59 is more than 30 min after the usual 23:10: also kept close.
        #expect(saturday.bedtime == saturday.usualBedtime!.addingTimeInterval(30 * 60))
        #expect(!saturday.isLimited)
    }

    @Test func latencyDefaultsToTwelveMinutesWithoutTimeInBed() throws {
        let nights = resolved((-5 ... 0).map { night($0, start: 690, end: 1130) })
        let need = SleepNeed(night: d(1), baseHours: 8, strainHours: 0, paybackHours: 0, debtBeforeHours: 0, previousDayStrain: nil)
        let plan = try #require(BedtimeAdvisor(timeZone: utc).plan(for: d(1), need: need, nights: nights))
        #expect(plan.latencyMinutes == 12)
        #expect(plan.idealBedtime == plan.wake.addingTimeInterval(-(8 * 3600 + 12 * 60)))
    }

    // MARK: Lowest heart rate

    @Test func nadirIsTheLowestRollingMeanAndLateInTheSecondHalf() throws {
        let start = d(0).startDate(in: utc).addingTimeInterval(-(12 * 60 + 12) * 60)   // 23:48
        let end = start.addingTimeInterval(424 * 60)                                       // 06:52
        var minutes: [HeartRateMinute] = []
        for minute in stride(from: 0, through: 424, by: 2) {
            // Falls to 48 bpm 247 min after sleep start (03:55), then rises.
            let t = Double(minute)
            var bpm = t <= 247 ? 62 - 14 * t / 247 : 48 + 10 * (t - 247) / 177
            if minute == 60 { bpm = 40 }   // a single artefact
            minutes.append(HeartRateMinute(start: start.addingTimeInterval(t * 60), bpm: bpm, source: .ouraAPI, isWorkout: false))
        }
        minutes.append(HeartRateMinute(start: end.addingTimeInterval(1800), bpm: 30, source: .ouraAPI, isWorkout: false))

        let nadir = try #require(NightNadirFinder().nadir(minutes, sleepStart: start, sleepEnd: end))

        #expect(abs(nadir.minutesAfterSleepStart - 247) <= 2)
        #expect(abs(nadir.bpm - 48) < 0.5)
        #expect(nadir.isLate)
        #expect(NightNadirFinder().curve(minutes, sleepStart: start, sleepEnd: end).count == 213)
    }

    @Test func dashboardCarriesTheSleepSummary() throws {
        let history = (-20 ... 0).map { night($0, start: 690, end: 1140, asleepMinutes: 420, inBedMinutes: 450) }
        let loads = (1...20).map { DailyLoad(day: d(-$0), trimp: 60) }
        let start = d(0).startDate(in: utc).addingTimeInterval(-30 * 60)
        let heartRates = (0..<450).map { Fixtures.hr(.ouraAPI, "hr\($0)", ISO8601DateFormatter().string(from: start.addingTimeInterval(Double($0) * 60)),
                                                     $0 == 120 ? 45 : 55) }
        let engine = MetricsEngine(settings: MetricsSettings(), timeZone: utc)

        let dashboard = engine.dashboard(day: day, workouts: [], heartRates: [], overrides: [], nights: history, loads: loads,
                                         nightHeartRates: heartRates)
        let sleep = try #require(dashboard.sleep)

        #expect(sleep.sleptHours == 7)
        #expect(sleep.efficiency == 420.0 / 450)
        #expect(sleep.debtHours > 1)
        #expect(sleep.need.paybackHours > 0)
        #expect(sleep.tonight.night == d(1))
        #expect(sleep.tonight.previousDayStrain == dashboard.strain.strain)
        #expect(sleep.bedtime?.latencyMinutes == 30)
        #expect(sleep.regularity?.startDeltaMinutes == 0)
        #expect(sleep.nadir != nil)
        #expect(!sleep.heartRate.isEmpty)
        #expect(abs(dashboard.sleepPerformance! - sleep.performance!) < 1e-9)
    }
}
