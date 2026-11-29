import Foundation
import Testing
@testable import SpartakusCore

/// A deterministic history with realistic night-to-night variation, so the robust spreads and not only their
/// floors are exercised. Medians: HRV ≈ 50 ms, lowest HR 41, sleep 8 h, breathing 15, SpO₂ 96.
struct RecoveryHistory {
    static let today = LocalDate(year: 2026, month: 11, day: 25)

    static func night(_ offset: Int, hrv: Double? = nil, lowestHR: Double? = nil, sleepHours: Double? = nil,
                      temperature: Double? = nil, respiratoryRate: Double? = nil, spo2: Double? = nil,
                      shiftMinutes: Double = 0) -> NightlyRecovery {
        let i = Double(abs(offset))
        var night = Fixtures.night(
            .ouraAPI, today.adding(days: offset).description,
            hrv: hrv ?? 50 * exp(0.12 * sin(1.7 * i)), lowestHR: lowestHR ?? 41 + (1.4 * sin(2.3 * i)).rounded(),
            sleepHours: sleepHours ?? 8 + 0.4 * sin(0.9 * i), temperature: temperature ?? 0.1 * sin(i),
            respiratoryRate: respiratoryRate ?? 15 + 0.3 * sin(1.1 * i), spo2: spo2 ?? 96 + 0.7 * sin(0.7 * i)
        )
        night.sleepStart.addTimeInterval(shiftMinutes * 60)
        night.sleepEnd.addTimeInterval(shiftMinutes * 60)
        return night
    }

    static func nights(_ days: Int = 60, through last: Int = -1) -> [NightlyRecovery] {
        (-days...last).map { night($0) }
    }

    static func resolved(_ nights: [NightlyRecovery]) -> [ResolvedNight] { NightlyRecoveryResolver().resolve(nights) }
}

@Suite("Recovery contributors")
struct RecoveryTests {
    let engine = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.berlin)
    let today = RecoveryHistory.today
    typealias H = RecoveryHistory

    func score(_ tonight: NightlyRecovery, history: [NightlyRecovery] = H.nights(), exertions: [LocalDate: Double]? = nil,
               loads: [DailyLoad] = [], engine: MetricsEngine? = nil) throws -> RecoveryScore {
        try #require((engine ?? self.engine).recovery(for: today, nights: H.resolved(history + [tonight]), exertions: exertions, loads: loads).score)
    }

    // MARK: Calibration

    @Test func calibratesForTheFirstTwoWeeks() {
        let nights = H.resolved(H.nights(13) + [H.night(0)])
        #expect(engine.recovery(for: today, nights: nights) == .calibrating(nights: 13, required: 14))
    }

    @Test func noDataWithoutTonight() {
        #expect(engine.recovery(for: today, nights: H.resolved(H.nights())) == .noData)
    }

    @Test func baselineIgnoresNightsOutsideSixtyDays() {
        let old = (-90 ... -61).map { H.night($0) }
        #expect(engine.recovery(for: today, nights: H.resolved(old + [H.night(0)])) == .calibrating(nights: 0, required: 14))
    }

    @Test func doesNotCompareSDNNWithRMSSDBaseline() throws {
        var watch = H.night(0)
        watch.ref = SourceRef(source: .appleWatch, recordID: "w")
        watch.hrvMetric = .sdnn
        watch.hrv = 30
        let result = try score(watch)

        #expect(result.contributor(.hrvLastNight) == nil)
        #expect(result.contributor(.hrvBalance) == nil)
        #expect(result.contributor(.restingHeartRate) != nil)
    }

    // MARK: Totals

    @Test func aTypicalNightIsOptimalEverywhere() throws {
        let result = try score(H.night(0, hrv: 50, lowestHR: 41, sleepHours: 8.2, temperature: 0, respiratoryRate: 15, spo2: 96))

        for contributor in result.contributors {
            #expect(contributor.score >= 85, "\(contributor.contributor) \(contributor.score)")
        }
        #expect(result.value >= 85)
        #expect(result.zone == .green)
        #expect(result.limit == nil)
        #expect(result.vitals.status == .normal)
        #expect(result.vitals.readings.count == 5)
    }

    /// The morning that started this: two beats above a narrow resting HR baseline used to cost ~75 points.
    @Test func twoBeatsAboveTheUsualRestingHeartRateStayGreen() throws {
        let pulse = try score(H.night(0, hrv: 50, lowestHR: 43, sleepHours: 8.2))
        let rhr = try #require(pulse.contributor(.restingHeartRate))
        #expect(rhr.score >= 70)
        #expect(rhr.reference == 41)
        #expect(pulse.value >= 80)

        let withLowerHRV = try score(H.night(0, hrv: 45, lowestHR: 43, sleepHours: 8.2))
        #expect(withLowerHRV.zone == .green)
        #expect(withLowerHRV.limit == nil)
    }

    @Test func aStronglyRaisedRestingHeartRateIsNotAveragedAway() throws {
        let result = try score(H.night(0, lowestHR: 46))

        #expect(result.limit == .acute(.restingHeartRate, cap: result.value))
        #expect(result.value <= 69)
        #expect(result.uncappedValue > result.value)
        #expect(result.vitals.readings[.heartRate]?.isHarmful == true)
    }

    @Test func feverTurnsTheDayRed() throws {
        let warm = try score(H.night(0, temperature: 0.2))
        #expect(warm.contributor(.temperature)?.score == 100)

        let fever = try score(H.night(0, temperature: 1.2))
        #expect(fever.zone == .red)
        #expect(fever.limit == .acute(.temperature, cap: fever.value))
        #expect(fever.vitals.readings[.temperature]?.isHarmful == true)
    }

    @Test func anHRVCrashCapsTheDayEvenWithABalancedStatus() throws {
        let result = try score(H.night(0, hrv: 30))

        #expect(result.value <= 69)
        #expect(result.limit == .acute(.hrvLastNight, cap: result.value))
        #expect(result.hrvStatus != nil)
    }

    @Test func severalVitalsOutsideTheirBandLimitTheTotal() throws {
        let two = try score(H.night(0, lowestHR: 44.6, respiratoryRate: 16.2))
        #expect(two.vitals.harmfulCount == 2)
        #expect(two.vitals.status == .unusual)
        #expect(two.limit == .vitals(count: 2, cap: 69))
        #expect(two.value == 69)

        let three = try score(H.night(0, lowestHR: 44.6, respiratoryRate: 16.2, spo2: 93.5))
        #expect(three.limit == .vitals(count: 3, cap: 59))
        #expect(three.zone == .red)
    }

    @Test func outsideTheBandMeansAchtung() throws {
        let result = try score(H.night(0, lowestHR: 44.6))
        let reading = try #require(result.vitals.readings[.heartRate])
        #expect(reading.isOutside)
        #expect(try #require(result.contributor(.restingHeartRate)).level == .payAttention)
        #expect(result.vitals.status == .single)

        let low = try score(H.night(0, lowestHR: 37))
        #expect(low.vitals.readings[.heartRate]?.isOutside == true)
        #expect(low.vitals.readings[.heartRate]?.isHarmful == false)
        #expect(low.contributor(.restingHeartRate)?.score == 100)
        #expect(try #require(low.vitals.readings[.heartRate]?.z) >= -3)
    }

    @Test func missingContributorsDropOutAndTheRestIsNormalised() throws {
        // Apple Watch only: no temperature, breathing or SpO₂.
        let strip = { (night: NightlyRecovery) -> NightlyRecovery in
            var night = night
            night.temperatureDeviation = nil
            night.respiratoryRate = nil
            night.oxygenSaturation = nil
            return night
        }
        let result = try score(strip(H.night(0)), history: H.nights().map(strip))

        #expect(result.contributor(.temperature) == nil)
        #expect(result.contributor(.respiratoryRate) == nil)
        #expect(result.vitals.readings[.oxygenSaturation] == nil)
        #expect(abs(result.contributors.map(\.weight).reduce(0, +) - 1) < 1e-9)
        #expect(abs(result.uncappedValue - result.contributors.map { $0.weight * $0.score }.reduce(0, +)) < 1e-9)
        #expect(abs(result.contributors.map(\.deduction).reduce(0, +) - (100 - result.uncappedValue)) < 1e-9)
    }

    // MARK: HRV status

    @Test func hrvStatusComparesTheWeekWithTheBand() throws {
        let balanced = try #require(try score(H.night(0)).hrvStatus)
        #expect(balanced.state == .balanced)
        #expect(balanced.nights == 7)
        #expect(balanced.lowerMs < balanced.meanMs && balanced.meanMs < balanced.upperMs)
        #expect(try score(H.night(0)).contributor(.hrvBalance)!.score >= 85)

        // A week clearly below the usual HRV, while tonight alone looks normal.
        let lowWeek = H.nights(60, through: -7) + (-6 ... -1).map { H.night($0, hrv: 38) }
        let low = try score(H.night(0, hrv: 50), history: lowWeek)
        #expect(low.hrvStatus?.state == .low)
        #expect(try #require(low.contributor(.hrvBalance)).score < 60)
    }

    @Test func hrvStatusNeedsThreeNightsOfTheWindowAndTheSamePhase() throws {
        let sparse = H.nights(60, through: -7) + [H.night(-3, hrv: nil)].map { night in var n = night; n.hrv = nil; return n }
        var tonight = H.night(0)
        tonight.hrv = 50
        let result = try score(tonight, history: sparse)
        #expect(result.hrvStatus == nil)
        #expect(result.contributor(.hrvBalance) == nil)

        // A phase that started three days ago has its own, too short baseline.
        var settings = MetricsSettings()
        settings.medication.phases = [MedicationPhase(kind: .pause, start: today.adding(days: -3))]
        let inputs = engine.recoveryInputs(nights: H.resolved(H.nights() + [H.night(0)]), exertions: [:], loads: [])
        #expect(RecoveryCalculator().hrvStatus(for: today, inputs: inputs, medication: settings.medication) == nil)
        #expect(RecoveryCalculator().hrvStatus(for: today, inputs: inputs, medication: MedicationSettings()) != nil)
    }

    // MARK: Sleep

    @Test func sleepDebtLowersSleepBalance() throws {
        let rested = try score(H.night(0, sleepHours: 8.5), history: (-60 ... -1).map { H.night($0, sleepHours: 8.5) })
        #expect(rested.contributor(.sleepBalance)?.score == 100)

        let short = try score(H.night(0, sleepHours: 7), history: (-60 ... -1).map { H.night($0, sleepHours: 7) })
        #expect(try #require(short.contributor(.sleepBalance)).score <= 50)
    }

    @Test func shiftedSleepTimesLowerRegularity() throws {
        let regular = try score(H.night(0))
        #expect(try #require(regular.contributor(.sleepRegularity)).score >= 85)

        let shifted = (-60 ... -7).map { H.night($0) } + (-6 ... -1).map { H.night($0, shiftMinutes: 120) }
        let result = try score(H.night(0, shiftMinutes: 120), history: shifted)
        #expect(try #require(result.contributor(.sleepRegularity)).score <= 50)
    }

    // MARK: Activity

    @Test func aHardDayBeforeLowersPreviousDayActivity() throws {
        var exertions = Dictionary(uniqueKeysWithValues: (2...29).map { (today.adding(days: -$0), 40.0) })
        exertions[today.adding(days: -1)] = 90
        let hard = try score(H.night(0), exertions: exertions)
        let activity = try #require(hard.contributor(.previousDayActivity))
        #expect(activity.score == 52)
        #expect(activity.reference == 40)

        let few = Dictionary(uniqueKeysWithValues: (1...10).map { (today.adding(days: -$0), 40.0) })
        #expect(try score(H.night(0), exertions: few).contributor(.previousDayActivity) == nil)
    }

    @Test func trainingTodayDoesNotChangeTheMorningScore() throws {
        let nights = H.nights() + [H.night(0)]
        let loads = (1...60).map { DailyLoad(day: today.adding(days: -$0), trimp: 100 + Double($0 % 5) * 20) }
        let start = today.startDate(in: Fixtures.berlin).addingTimeInterval(17 * 3600)
        let workout = Workout(ref: SourceRef(source: .appleWatch, recordID: "run"), activityName: "running",
                              start: start, end: start.addingTimeInterval(3600))
        let heartRates = (0..<60).map { minute in
            HeartRateSample(ref: SourceRef(source: .appleWatch, recordID: "hr\(minute)"), timestamp: start.addingTimeInterval(Double(minute) * 60),
                            bpm: 165, context: .workout)
        }

        let rest = engine.dashboard(day: today, workouts: [], heartRates: [], overrides: [], nights: nights, loads: loads)
        let trained = engine.dashboard(day: today, workouts: [workout], heartRates: heartRates, overrides: [], nights: nights, loads: loads)

        #expect(try #require(trained.exertion?.exertion) > (try #require(rest.exertion?.exertion)))
        #expect(try #require(rest.recovery.score).contributor(.activityBalance) != nil)
        #expect(rest.recovery == trained.recovery)
    }

    // MARK: History

    @Test func historyEqualsTheSingleDayCalculation() throws {
        let nights = H.resolved((-150...0).map { H.night($0) })
        let loads = (-150...0).map { DailyLoad(day: today.adding(days: $0), trimp: 80 + Double(abs($0) % 7) * 15) }

        let history = engine.recoveryHistory(nights: nights, loads: loads)

        #expect(history.count == nights.count)
        for night in nights {
            #expect(history[night.night] == engine.recovery(for: night.night, nights: nights, loads: loads))
        }
        #expect(history[today]?.score?.contributor(.activityBalance) != nil)
    }

    @Test func dashboardCarriesTheHRVStatusOfTheLastFourWeeks() {
        let dashboard = engine.dashboard(day: today, workouts: [], heartRates: [], overrides: [], nights: H.nights(90) + [H.night(0)], loads: [])

        #expect(dashboard.hrvStatusHistory.count == 28)
        #expect(dashboard.hrvStatusHistory.last?.day == today)
        #expect(dashboard.hrvStatusHistory.first?.day == today.adding(days: -27))
        #expect(engine.nightHistoryDays == 89)
    }

    // MARK: Building blocks

    @Test func curvesHitTheirAnchorsAndStayFlatBeyond() {
        let curve = ReadinessConfig().deviation
        #expect(curve.score(-5) == 100)
        #expect(curve.score(0) == 92)
        #expect(curve.score(2) == 60)
        #expect(curve.score(2.5) == 47.5)
        #expect(curve.score(9) == 5)
        let temperature = ReadinessConfig().temperature
        #expect(temperature.score(0) == 100)
        #expect(abs(temperature.score(0.45) - 80) < 1e-9)
    }

    @Test func levelsAndZonesFollowTheirBoundaries() {
        #expect(ContributorLevel(score: 85) == .optimal)
        #expect(ContributorLevel(score: 84.9) == .good)
        #expect(ContributorLevel(score: 70) == .good)
        #expect(ContributorLevel(score: 69.9) == .fair)
        #expect(ContributorLevel(score: 60) == .fair)
        #expect(ContributorLevel(score: 59.9) == .payAttention)
        #expect(RecoveryZone(score: 70) == .green)
        #expect(RecoveryZone(score: 69.9) == .yellow)
        #expect(RecoveryZone(score: 60) == .yellow)
        #expect(RecoveryZone(score: 59.9) == .red)
    }

    @Test func robustStatsUseTheirFloors() throws {
        let flat = try #require(RobustStats([41, 41, 41, 41, 42, 40, 41], minimumCount: 7, minimumSD: 1.5, minimumSDFraction: 0.03))
        #expect(flat.center == 41)
        #expect(flat.sd == 1.5)
        #expect(RobustStats([41, 42], minimumCount: 7, minimumSD: 1.5) == nil)
        let wide = try #require(RobustStats([30, 40, 50, 60, 70, 80, 90], minimumCount: 7, minimumSD: 1))
        #expect(abs(wide.sd - 1.4826 * 20) < 1e-9)
    }

    @Test func calendarFreeDayArithmeticMatchesTheCalendar() {
        let start = LocalDate(year: 1999, month: 12, day: 28)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Fixtures.utc
        for offset in stride(from: -800, through: 10_000, by: 37) {
            let expected = LocalDate(calendar.date(byAdding: .day, value: offset, to: start.startDate(in: Fixtures.utc))!, in: Fixtures.utc)
            #expect(start.adding(days: offset) == expected)
            #expect(start.days(until: expected) == offset)
        }
        #expect(LocalDate(year: 2024, month: 2, day: 28).adding(days: 1) == LocalDate(year: 2024, month: 2, day: 29))
        #expect(LocalDate(year: 1970, month: 1, day: 1).dayNumber == 0)
    }
}

@Suite("Recovery settings migration")
struct RecoverySettingsMigrationTests {
    /// `RecoveryConfig` as older app versions decode it: synthesized, every key required.
    struct LegacyWeights: Decodable {
        var hrv: Double
        var restingHeartRate: Double
        var sleep: Double
        var temperaturePenaltyPerDegree: Double
        var temperatureTolerance: Double
        var sleepHoursPerZ: Double
        var spread: Double
    }

    struct LegacyRecoveryConfig: Decodable {
        var baselineDays: Int
        var calibrationNights: Int
        var weights: LegacyWeights
    }

    struct LegacySettings: Decodable {
        var recovery: LegacyRecoveryConfig
    }

    @Test func olderVersionsCanStillDecodeTheSyncedSettings() throws {
        var settings = MetricsSettings()
        settings.medication.phases = [MedicationPhase(kind: .betaBlocker, start: LocalDate(year: 2026, month: 1, day: 1))]
        let data = try JSONEncoder().encode(settings)

        #expect(throws: Never.self) { try JSONDecoder().decode(LegacySettings.self, from: data) }
        #expect(try JSONDecoder().decode(MetricsSettings.self, from: data) == settings)
    }

    @Test func partialRecoveryConfigsDecodeWithoutLosingTheRest() throws {
        var settings = MetricsSettings()
        settings.medication.phases = [MedicationPhase(kind: .betaBlocker, start: LocalDate(year: 2026, month: 1, day: 1))]
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        json["recovery"] = ["baselineDays": 45]

        let decoded = try JSONDecoder().decode(MetricsSettings.self, from: JSONSerialization.data(withJSONObject: json))

        #expect(decoded.recovery.baselineDays == 45)
        #expect(decoded.recovery.calibrationNights == 14)
        #expect(decoded.recovery.weights == RecoveryWeights())
        #expect(decoded.medication.phases.count == 1)

        let oldWeights = #"{"hrv":0.5,"restingHeartRate":0.3,"sleep":0.2}"#
        #expect(try JSONDecoder().decode(RecoveryWeights.self, from: Data(oldWeights.utf8)).spread == 1.5)
    }
}

