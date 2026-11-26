import Foundation
import Testing
@testable import StrainCore

@Suite("Medication phases")
struct MedicationTests {
    let day = LocalDate(year: 2026, month: 11, day: 26)

    func d(_ offset: Int) -> LocalDate { day.adding(days: offset) }

    /// Nights from `from` through `to` (offsets from `day`), resting HR and HRV per offset.
    func nights(_ from: Int, _ to: Int, lowestHR: (Int) -> Double = { 50 + Double(abs($0) % 3) },
                hrv: (Int) -> Double = { 50 + Double(abs($0) % 4) }, sleepHours: Double = 8) -> [NightlyRecovery] {
        (from...to).map { Fixtures.night(.ouraAPI, d($0).description, hrv: hrv($0), lowestHR: lowestHR($0), sleepHours: sleepHours) }
    }

    func resolved(_ nights: [NightlyRecovery]) -> [ResolvedNight] {
        NightlyRecoveryResolver().resolve(nights)
    }

    func settings(_ phases: [MedicationPhase], age: Int = 40) -> MetricsSettings {
        var settings = MetricsSettings()
        settings.profile.age = age
        settings.medication.phases = phases
        return settings
    }

    // MARK: Without phases nothing changes

    /// The recovery algorithm as it was before medication phases, kept verbatim as a reference.
    func legacyRecovery(for day: LocalDate, nights: [ResolvedNight], sleepNeedHours: Double, config: RecoveryConfig = .init()) -> Double? {
        guard let today = nights.first(where: { $0.night == day })?.recovery else { return nil }
        let window = day.adding(days: -config.baselineDays)...day.adding(days: -1)
        let baseline = nights.map(\.recovery).filter { window.contains($0.night) }
        guard baseline.filter({ $0.hrv != nil || $0.lowestHeartRate != nil }).count >= config.calibrationNights else { return nil }
        let w = config.weights
        let clamp = { (z: Double) in min(3, max(-3, z)) }
        let hrvStats = Stats(baseline.filter { $0.hrvMetric == today.hrvMetric }.compactMap(\.hrv).filter { $0 > 0 }.map(log), minimumSD: 0.05)
        let hrvZ = today.hrv.flatMap { value in hrvStats.map { clamp((log(value) - $0.mean) / $0.sd) } }
        let rhrStats = Stats(baseline.compactMap(\.lowestHeartRate), minimumSD: 1)
        let rhrZ = today.lowestHeartRate.flatMap { value in rhrStats.map { clamp(-(value - $0.mean) / $0.sd) } }
        let sleepZ = min(1, max(-3, (today.sleepDuration / 3600 - sleepNeedHours) / w.sleepHoursPerZ))
        let available = [(hrvZ, w.hrv), (rhrZ, w.restingHeartRate), (Optional(sleepZ), w.sleep)].compactMap { z, weight in z.map { ($0, weight) } }
        let combined = available.map { $0.0 * $0.1 }.reduce(0, +) / available.map(\.1).reduce(0, +)
        let penalty = max(0, abs(today.temperatureDeviation ?? 0) - w.temperatureTolerance) * w.temperaturePenaltyPerDegree
        return 100 * 0.5 * (1 + erf((combined - penalty) * w.spread / 2.squareRoot()))
    }

    @Test func withoutPhasesEverythingIsCalculatedAsBefore() {
        let raw = nights(-70, 0, lowestHR: { 48 + Double(abs($0 * 7) % 9) }, hrv: { 40 + Double(abs($0 * 5) % 23) }, sleepHours: 7.2)
        let all = resolved(raw)
        for override in [nil, 177.0] {
            var settings = MetricsSettings()
            settings.profile.age = 52
            settings.profile = UserProfile(age: 52, maxHeartRateOverride: override)
            let engine = MetricsEngine(settings: settings, timeZone: Fixtures.utc)
            for offset in [-50, -20, -3, 0] {
                let legacyResting = median(all.filter { (d(offset).adding(days: -29)...d(offset)).contains($0.night) }.compactMap(\.recovery.lowestHeartRate))
                #expect(engine.bounds(nights: all, asOf: d(offset)) == settings.profile.heartRateBounds(baselineResting: legacyResting))
                #expect(engine.bounds(nights: all, asOf: d(offset), workoutPeaks: (0..<20).map { WorkoutPeak(day: d(-$0), bpm: 150) })
                        == settings.profile.heartRateBounds(baselineResting: legacyResting))
                // Sleep compares with the dynamic need of the night (DECISIONS.md, 1); phases change nothing else.
                let need = engine.sleepNeeds(nights: all, strains: [:]).need(for: d(offset)).totalHours
                #expect(need > 8)
                let expected = legacyRecovery(for: d(offset), nights: all, sleepNeedHours: need)
                let actual = engine.recovery(for: d(offset), nights: all).score
                #expect(expected != nil)
                #expect(actual?.value == expected)
                #expect(actual?.weights == ComponentWeights(hrv: 0.5, restingHeartRate: 0.3, sleep: 0.2))
            }
            let dashboard = engine.dashboard(day: day, workouts: [], heartRates: [], overrides: [], nights: raw, loads: [])
            #expect(dashboard.segment == .unbounded)
            #expect(dashboard.phase == nil)
            #expect(dashboard.maxHeartRate.origin == (override == nil ? .formula : .manual))
        }
    }

    @Test func settingsSavedBeforeMedicationStillDecode() throws {
        var old = MetricsSettings()
        old.profile = UserProfile(age: 44, maxHeartRateOverride: 181)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json["medication"] = nil
        var profile = json["profile"] as! [String: Any]
        profile["maxHeartRateSource"] = nil
        json["profile"] = profile
        let decoded = try JSONDecoder().decode(MetricsSettings.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.medication.phases.isEmpty)
        #expect(decoded.medication.detectRestingHeartRateJumps)
        #expect(decoded.profile.maxHeartRateSource == .manual)
        #expect(decoded.profile.maxHeartRate == 181)
        #expect(decoded == old)

        profile["maxHeartRateOverride"] = nil
        json["profile"] = profile
        let withoutOverride = try JSONDecoder().decode(MetricsSettings.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(withoutOverride.profile.maxHeartRateSource == .formula)
    }

    @Test func phasesRoundTripThroughJSON() throws {
        let phase = MedicationPhase(kind: .betaBlocker, start: d(-10), maxHeartRateSource: .manual, maxHeartRate: 150, note: "Bisoprolol 5 mg")
        let settings = settings([phase, MedicationPhase(kind: .pause, start: d(-40), end: d(-11), maxHeartRateSource: .formula)])
        let decoded = try JSONDecoder().decode(MetricsSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
    }

    // MARK: Schedule

    @Test func scheduleCutsTheCalendarIntoSegments() {
        let first = MedicationPhase(kind: .betaBlocker, start: d(-300), end: d(-200))
        let pause = MedicationPhase(kind: .pause, start: d(-199), end: d(-100))
        let second = MedicationPhase(kind: .betaBlocker, start: d(-80))
        let schedule = MedicationSchedule([second, pause, first])

        #expect(schedule.segments.count == 5)
        #expect(schedule.segment(on: d(-400)) == PhaseSegment(phase: nil, start: nil, end: d(-301)))
        #expect(schedule.phase(on: d(-250)) == first)
        #expect(schedule.phase(on: d(-150)) == pause)
        #expect(schedule.segment(on: d(-90)) == PhaseSegment(phase: nil, start: d(-99), end: d(-81)))
        #expect(schedule.phase(on: day) == second)
        #expect(schedule.previousPhase(like: second) == first)
        #expect(schedule.previousPhase(like: pause) == nil)
    }

    @Test func overlappingPhasesResolveToTheLaterStart() {
        let open = MedicationPhase(kind: .betaBlocker, start: d(-100))
        let later = MedicationPhase(kind: .other, start: d(-30), end: d(-20))
        let schedule = MedicationSchedule([open, later])
        #expect(schedule.phase(on: d(-31)) == open)
        #expect(schedule.phase(on: d(-25)) == later)
        #expect(schedule.phase(on: d(-10)) == nil)
    }

    // MARK: Bounds per phase

    @Test func boundsComeFromThePhaseTheDayLiesIn() {
        let phase = MedicationPhase(kind: .betaBlocker, start: d(-9), maxHeartRateSource: .manual, maxHeartRate: 150)
        let engine = MetricsEngine(settings: settings([phase], age: 40), timeZone: Fixtures.utc)
        let all = resolved(nights(-60, 0, lowestHR: { $0 >= -9 ? 52 : 62 }))

        let inPhase = engine.bounds(nights: all, asOf: day)
        #expect(inPhase.max == 150)
        #expect(inPhase.resting == 52)

        let before = engine.bounds(nights: all, asOf: d(-10))
        #expect(before.max == 180)
        #expect(before.resting == 62)
    }

    @Test func restingBaselineCountsOnlyNightsOfThePhase() {
        let phase = MedicationPhase(kind: .betaBlocker, start: d(-2))
        let all = resolved(nights(-40, 0, lowestHR: { $0 >= -2 ? 54 : 62 }))
        let segment = MedicationSchedule([phase]).segment(on: day)
        #expect(RestingHeartRateBaseline.estimate(from: all, asOf: day, in: segment) == 54)
        #expect(RestingHeartRateBaseline.estimate(from: all, asOf: day) == 62)

        var manual = phase
        manual.restingHeartRate = 49
        #expect(MetricsEngine(settings: settings([manual])).bounds(nights: all, asOf: day).resting == 49)
    }

    @Test func maxHeartRateFromWorkoutsNeedsEightWorkoutsOfThePhase() {
        let earlier = MedicationPhase(kind: .betaBlocker, start: d(-300), end: d(-201), maxHeartRateSource: .manual, maxHeartRate: 155)
        let pause = MedicationPhase(kind: .pause, start: d(-200), end: d(-31), maxHeartRateSource: .formula)
        let current = MedicationPhase(kind: .betaBlocker, start: d(-30), maxHeartRateSource: .workouts)
        let engine = MetricsEngine(settings: settings([earlier, pause, current], age: 40), timeZone: Fixtures.utc)
        let pausePeaks = (0..<20).map { WorkoutPeak(day: d(-100 - $0), bpm: 175) }

        let seven = pausePeaks + (1...7).map { WorkoutPeak(day: d(-$0), bpm: 150 + Double($0)) }
        #expect(engine.bounds(nights: [], asOf: day, workoutPeaks: seven).max == 155)
        let profile = engine.heartRateProfile(nights: [], asOf: day, workoutPeaks: seven)
        #expect(profile.maxHeartRate.origin == .previousPhase(earlier))
        #expect(profile.workoutCount == 7)
        #expect(profile.workoutMaxHeartRate == nil)

        // 11 peaks 141…151: 90th percentile by nearest rank is the 10th value.
        let eleven = pausePeaks + (1...11).map { WorkoutPeak(day: d(-$0), bpm: 140 + Double($0)) }
        let estimate = engine.heartRateProfile(nights: [], asOf: day, workoutPeaks: eleven)
        #expect(estimate.maxHeartRate == MaxHeartRateEstimate(value: 150, origin: .workouts(count: 11)))
        #expect(engine.bounds(nights: [], asOf: d(-150), workoutPeaks: eleven).max == 180)
    }

    @Test func withoutAnEarlierPhaseTheFormulaBridgesTheGap() {
        let current = MedicationPhase(kind: .betaBlocker, start: d(-30), maxHeartRateSource: .workouts)
        let engine = MetricsEngine(settings: settings([current], age: 40))
        let peaks = (1...3).map { WorkoutPeak(day: d(-$0), bpm: 150) }
        #expect(engine.heartRateProfile(nights: [], asOf: day, workoutPeaks: peaks).maxHeartRate == MaxHeartRateEstimate(value: 180, origin: .formula))
    }

    // MARK: Recovery per phase

    @Test func recoveryCalibratesAgainAfterAPhaseChange() {
        let all = resolved(nights(-80, 0, lowestHR: { $0 >= -4 ? 54 : 62 }))
        let phase = MedicationPhase(kind: .betaBlocker, start: d(-4))
        let engine = MetricsEngine(settings: settings([phase]))
        #expect(MetricsEngine(settings: settings([])).recovery(for: day, nights: all).score != nil)
        #expect(engine.recovery(for: day, nights: all) == .calibrating(nights: 4, required: 14))
        #expect(engine.recovery(for: d(-5), nights: all).score != nil)

        let longer = resolved(nights(-80, 14, lowestHR: { $0 >= -4 ? 54 : 62 }))
        let score = engine.recovery(for: d(10), nights: longer).score
        #expect(score?.baselineNights == 14)
        #expect(score?.restingHeartRateBaseline == 54)
    }

    @Test func betaBlockerPhasesUseTheirOwnWeights() {
        let all = resolved(nights(-40, 0))
        let betaBlocker = MedicationPhase(kind: .betaBlocker, start: d(-30))
        let pause = MedicationPhase(kind: .pause, start: d(-30))

        let reduced = MetricsEngine(settings: settings([betaBlocker])).recovery(for: day, nights: all).score
        #expect(reduced?.weights == ComponentWeights(hrv: 0.6, restingHeartRate: 0.1, sleep: 0.3))

        let standard = MetricsEngine(settings: settings([pause])).recovery(for: day, nights: all).score
        #expect(standard?.weights == ComponentWeights(hrv: 0.5, restingHeartRate: 0.3, sleep: 0.2))

        var off = settings([betaBlocker])
        off.medication.reduceRestingHeartRateWeight = false
        #expect(MetricsEngine(settings: off).recovery(for: day, nights: all).score?.weights == standard?.weights)
    }

    @Test func weightsChangeTheScore() {
        // Resting HR far better than usual, HRV as usual: counts a lot without, little with beta blocker.
        let all = resolved(nights(-40, 0, lowestHR: { $0 == 0 ? 44 : 50 + Double(abs($0) % 3) }, hrv: { _ in 50 }))
        let phase = MedicationPhase(kind: .betaBlocker, start: d(-30))
        let without = MetricsEngine(settings: settings([MedicationPhase(kind: .pause, start: d(-30))])).recovery(for: day, nights: all).score!
        let with = MetricsEngine(settings: settings([phase])).recovery(for: day, nights: all).score!
        #expect(with.value < without.value)
    }

    // MARK: Jump detection

    @Test func detectsThreeNightsBelowTheBaseline() throws {
        let all = resolved(nights(-40, 0, lowestHR: { $0 >= -2 ? 54 : 60 }))
        let jump = try #require(RestingHeartRateJumpDetector().detect(nights: all, asOf: day))
        #expect(jump.since == d(-2))
        #expect(jump.nights == 3)
        #expect(jump.baseline == 60)
        #expect(jump.delta == -6)
    }

    @Test func runLongerThanThreeNightsReportsItsFirstNight() throws {
        let all = resolved(nights(-40, 0, lowestHR: { $0 >= -4 ? 67 : 60 }))
        let jump = try #require(RestingHeartRateJumpDetector().detect(nights: all, asOf: day))
        #expect(jump.since == d(-4))
        #expect(jump.delta == 7)
    }

    @Test func noJumpForSmallOrShortOrMixedDeviations() {
        let detector = RestingHeartRateJumpDetector()
        #expect(detector.detect(nights: resolved(nights(-40, 0, lowestHR: { $0 >= -2 ? 55 : 60 })), asOf: day) == nil)
        #expect(detector.detect(nights: resolved(nights(-40, 0, lowestHR: { $0 >= -1 ? 50 : 60 })), asOf: day) == nil)
        #expect(detector.detect(nights: resolved(nights(-40, 0, lowestHR: { $0 == -1 ? 68 : ($0 >= -2 ? 52 : 60) })), asOf: day) == nil)
        #expect(detector.detect(nights: resolved(nights(-40, 0, lowestHR: { $0 >= -2 ? 54 : 60 }).filter { $0.night != d(-1) }), asOf: day) == nil)
        #expect(detector.detect(nights: resolved(nights(-5, 0, lowestHR: { $0 >= -2 ? 54 : 60 })), asOf: day) == nil)
    }

    @Test func enteringThePhaseResolvesTheJump() {
        let raw = nights(-40, 0, lowestHR: { $0 >= -2 ? 54 : 60 })
        let without = MetricsEngine(settings: settings([]))
        #expect(without.dashboard(day: day, workouts: [], heartRates: [], overrides: [], nights: raw, loads: []).jump != nil)

        let with = MetricsEngine(settings: settings([MedicationPhase(kind: .betaBlocker, start: d(-2))]))
        let dashboard = with.dashboard(day: day, workouts: [], heartRates: [], overrides: [], nights: raw, loads: [])
        #expect(dashboard.jump == nil)
        #expect(dashboard.recovery == .calibrating(nights: 2, required: 14))

        var off = settings([])
        off.medication.detectRestingHeartRateJumps = false
        #expect(MetricsEngine(settings: off).dashboard(day: day, workouts: [], heartRates: [], overrides: [], nights: raw, loads: []).jump == nil)
    }

    // MARK: Trends

    func vitals(_ kind: VitalKind, _ from: Int, _ to: Int, value: (Int) -> Double) -> [VitalSample] {
        (from...to).map {
            VitalSample(ref: SourceRef(source: .appleWatch, recordID: "\(kind)\($0)"), kind: kind,
                        date: d($0).startDate(in: Fixtures.utc).addingTimeInterval(12 * 3600), day: d($0), value: value($0))
        }
    }

    @Test func comparesPhasesAgainstTheDaysWithoutMedication() throws {
        let earlier = MedicationPhase(kind: .betaBlocker, start: d(-300), end: d(-201))
        let pause = MedicationPhase(kind: .pause, start: d(-200), end: d(-101))
        let current = MedicationPhase(kind: .betaBlocker, start: d(-100))
        let rhr: (Int) -> Double = { offset in
            switch offset {
            case ..<(-300): 62
            case ..<(-200): 54
            case ..<(-100): 60
            default: 56
            }
        }
        let summary = TrendCalculator(schedule: MedicationSchedule([earlier, pause, current])).summary(
            nights: resolved(nights(-400, 0, lowestHR: rhr, hrv: { _ in 45 })),
            vitals: vitals(.walkingHeartRate, -400, 0) { rhr($0) + 30 } + vitals(.heartRateRecovery, -400, 0) { _ in 26 },
            today: day
        )

        #expect(summary.comparison.map(\.kind) == [.phase(current), .phase(pause), .phase(earlier), .withoutMedication])
        #expect(summary.comparison.map { $0.medians[.restingHeartRate] } == [56, 60, 54, 62])
        #expect(summary.comparison.map { $0.medians[.walkingHeartRate] } == [86, 90, 84, 92])
        #expect(summary.comparison.map(\.isReference) == [false, false, false, true])
        #expect(summary.comparison[0].nights == 101)
        #expect(summary.comparison[3].last == d(-301))
        #expect(summary.recent[.heartRateRecovery] == 26)
        #expect(summary.hrvMetric == .rmssd)
    }

    @Test func withoutPhasesComparesCalendarYears() {
        let nights = (0..<800).map { offset -> NightlyRecovery in
            let night = d(-offset)
            return Fixtures.night(.ouraAPI, night.description, lowestHR: Double(night.year - 1970))
        }
        let summary = TrendCalculator(schedule: MedicationSchedule([])).summary(nights: resolved(nights), vitals: [], today: day)
        #expect(summary.comparison.map(\.kind) == [.year(2026), .year(2025), .year(2024)])
        #expect(summary.comparison.map { $0.medians[.restingHeartRate] } == [56, 55, 54])
        #expect(summary.comparison.allSatisfy { !$0.isReference })
        #expect(summary.restingHeartRateByMonth.last == MonthlyValue(month: LocalDate(year: 2026, month: 11, day: 1), median: 56, count: 26))
    }

    @Test func hrvMetricsAreNeverMixed() {
        let rmssd = (0..<10).map { Fixtures.night(.ouraAPI, d(-$0).description, hrv: 60, metric: .rmssd) }
        let sdnn = (10..<14).map { Fixtures.night(.appleWatch, d(-$0).description, hrv: 30, metric: .sdnn) }
        let summary = TrendCalculator(schedule: MedicationSchedule([])).summary(nights: resolved(rmssd + sdnn), vitals: [], today: day)
        #expect(summary.hrvMetric == .rmssd)
        #expect(summary.comparison.first?.medians[.hrv] == 60)
    }

    // MARK: Day packages

    @Test func packagesWithoutVitalsKeepTheirBytes() throws {
        let package = DayPackage(day: day, timeZone: Fixtures.utc, workouts: [], nights: [Fixtures.night(.ouraAPI, day.description)],
                                 activities: [], heartRates: [])
        let encoded = try DayPackageCodec.encode(package)
        let json = try (encoded.payload as NSData).decompressed(using: .zlib) as Data
        #expect(!String(decoding: json, as: UTF8.self).contains("vitals"))
        #expect(try DayPackageCodec.decode(encoded) == package)

        let withVitals = DayPackage(day: day, timeZone: Fixtures.utc, workouts: [], nights: [], activities: [], heartRates: [],
                                    vitals: vitals(.vo2Max, -1, 1) { _ in 42 })
        #expect(withVitals.vitals.count == 1)
        #expect(try DayPackageCodec.decode(DayPackageCodec.encode(withVitals)) == withVitals)
    }
}

@Suite("Vitals of a day")
struct VitalDayValueTests {
    @Test func baselineOnlyFromTheSameSegment() {
        let day = LocalDate(year: 2026, month: 11, day: 26)
        let samples = (0...20).map { offset in
            VitalSample(ref: SourceRef(source: .appleWatch, recordID: "w\(offset)"), kind: .walkingHeartRate,
                        date: day.adding(days: -offset).startDate(in: Fixtures.utc), day: day.adding(days: -offset),
                        value: offset <= 5 ? 84 : 92)
        }
        let without = TrendCalculator(schedule: MedicationSchedule([])).dayValue(.walkingHeartRate, vitals: samples, on: day)
        #expect(without.value == 84)
        #expect(without.baseline == 92)
        let phase = MedicationPhase(kind: .betaBlocker, start: day.adding(days: -5))
        let with = TrendCalculator(schedule: MedicationSchedule([phase])).dayValue(.walkingHeartRate, vitals: samples, on: day)
        #expect(with.baseline == 84)
    }
}
