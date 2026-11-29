import Foundation

/// Legacy: the weights of the z-score model. No longer read (the contributor model lives in `ReadinessConfig`),
/// but still encoded with all keys, because older app versions on other devices decode the synced settings
/// strictly and would otherwise fall back to defaults and lose profile and medication phases.
public struct RecoveryWeights: Codable, Sendable, Hashable {
    public var hrv = 0.5
    public var restingHeartRate = 0.3
    public var sleep = 0.2
    public var temperaturePenaltyPerDegree = 2.0
    public var temperatureTolerance = 0.3
    public var sleepHoursPerZ = 1.0
    public var spread = 1.5

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = RecoveryWeights()
        hrv = try container.decodeIfPresent(Double.self, forKey: .hrv) ?? defaults.hrv
        restingHeartRate = try container.decodeIfPresent(Double.self, forKey: .restingHeartRate) ?? defaults.restingHeartRate
        sleep = try container.decodeIfPresent(Double.self, forKey: .sleep) ?? defaults.sleep
        temperaturePenaltyPerDegree = try container.decodeIfPresent(Double.self, forKey: .temperaturePenaltyPerDegree)
            ?? defaults.temperaturePenaltyPerDegree
        temperatureTolerance = try container.decodeIfPresent(Double.self, forKey: .temperatureTolerance) ?? defaults.temperatureTolerance
        sleepHoursPerZ = try container.decodeIfPresent(Double.self, forKey: .sleepHoursPerZ) ?? defaults.sleepHoursPerZ
        spread = try container.decodeIfPresent(Double.self, forKey: .spread) ?? defaults.spread
    }
}

public struct RecoveryConfig: Codable, Sendable, Hashable {
    public var baselineDays = 60
    public var calibrationNights = 14
    /// Legacy, see `RecoveryWeights`.
    public var weights = RecoveryWeights()

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = RecoveryConfig()
        baselineDays = try container.decodeIfPresent(Int.self, forKey: .baselineDays) ?? defaults.baselineDays
        calibrationNights = try container.decodeIfPresent(Int.self, forKey: .calibrationNights) ?? defaults.calibrationNights
        weights = try container.decodeIfPresent(RecoveryWeights.self, forKey: .weights) ?? defaults.weights
    }
}

/// Zones of the total: green = Oura's Optimal and Gut, yellow = Mäßig, red = Achtung.
public enum RecoveryZone: String, Codable, Sendable {
    case green
    case yellow
    case red

    public init(score: Double) {
        switch score {
        case 70...: self = .green
        case 60..<70: self = .yellow
        default: self = .red
        }
    }
}

public struct RecoveryScore: Hashable, Sendable {
    public var value: Double
    public var zone: RecoveryZone
    /// The weighted mean before the limit.
    public var uncappedValue: Double
    /// Contributors with a value and a weight, in `RecoveryContributor.allCases` order.
    public var contributors: [RecoveryContributorScore]
    /// Set when it lowered the total.
    public var limit: RecoveryLimit?
    public var vitals: NightVitals
    public var hrvStatus: HRVStatus?
    /// Nights the baseline consists of (same phase, last `baselineDays`).
    public var baselineNights: Int
    /// The need the sleep contributor compared against (dynamic, see `SleepNeedCalculator`).
    public var sleepNeedHours: Double
    public var sleepDeltaHours: Double
    /// Beta-blocker phase: resting HR counts with a reduced weight.
    public var isRestingHeartRateReduced: Bool

    public func contributor(_ contributor: RecoveryContributor) -> RecoveryContributorScore? {
        contributors.first { $0.contributor == contributor }
    }

    /// Largest deduction first.
    public var byDeduction: [RecoveryContributorScore] {
        contributors.sorted { $0.deduction > $1.deduction }
    }
}

public enum RecoveryResult: Hashable, Sendable {
    case noData
    case calibrating(nights: Int, required: Int)
    case score(RecoveryScore)

    public var score: RecoveryScore? {
        if case let .score(score) = self { score } else { nil }
    }
}

/// Everything recovery reads, keyed by day, built once per screen or history so each night only looks up its
/// windows (no quadratic scans over years of nights).
public struct RecoveryInputs: Sendable {
    let nights: [LocalDate: NightlyRecovery]
    let needs: SleepNeedCalculator
    let exertions: [LocalDate: Double]
    let acwr: [LocalDate: Double]
    let sleepTimes: [LocalDate: SleepTimes]

    /// `load`: the training-load series; the ACWR of the day before a night counts (a morning score must not
    /// change while you train).
    public init(nights: [ResolvedNight], needs: SleepNeedCalculator, exertions: [LocalDate: Double],
                load: [TrainingLoadPoint], sleepTimes: [LocalDate: SleepTimes]) {
        self.nights = Dictionary(nights.map { ($0.night, $0.recovery) }, uniquingKeysWith: { first, _ in first })
        self.needs = needs
        self.exertions = exertions
        acwr = Dictionary(load.compactMap { point in point.acwr.map { (point.day, $0) } }, uniquingKeysWith: { _, last in last })
        self.sleepTimes = sleepTimes
    }
}

/// Recovery as a weighted mean of contributor scores with an acute limit (DECISIONS.md, 4).
public struct RecoveryCalculator: Sendable {
    public var config: RecoveryConfig
    public var readiness: ReadinessConfig

    public init(config: RecoveryConfig = .init(), readiness: ReadinessConfig = .init()) {
        self.config = config
        self.readiness = readiness
    }

    /// Nights of the same medication segment in the `baselineDays` before `day`, newest first.
    func baseline(before day: LocalDate, inputs: RecoveryInputs, segment: PhaseSegment) -> [NightlyRecovery] {
        (1...max(1, config.baselineDays)).compactMap { offset in
            let night = day.adding(days: -offset)
            return segment.contains(night) ? inputs.nights[night] : nil
        }
    }

    public func recovery(for day: LocalDate, inputs: RecoveryInputs, medication: MedicationSettings = .init()) -> RecoveryResult {
        guard let tonight = inputs.nights[day] else { return .noData }
        let segment = medication.schedule.segment(on: day)
        let baseline = baseline(before: day, inputs: inputs, segment: segment)
        let usable = baseline.filter { $0.hrv != nil || $0.lowestHeartRate != nil }
        guard usable.count >= config.calibrationNights else {
            return .calibrating(nights: usable.count, required: config.calibrationNights)
        }

        let r = readiness
        var scores: [RecoveryContributor: (score: Double, value: Double, reference: Double?)] = [:]
        var readings: [NightVital: NightVitalReading] = [:]

        // Resting heart rate: higher hurts.
        let rhrStats = RobustStats(baseline.compactMap(\.lowestHeartRate), minimumCount: r.minimumBaselineValues,
                                   minimumSD: r.restingHeartRateMinimumSD, minimumSDFraction: r.restingHeartRateMinimumSDFraction)
        if let value = tonight.lowestHeartRate {
            if let rhrStats { scores[.restingHeartRate] = (r.deviation.score(rhrStats.z(value)), value, rhrStats.center) }
            readings[.heartRate] = reading(.heartRate, value: value, stats: rhrStats, harmfulWhenHigh: true)
        }

        // HRV of the night, in ln: lower hurts. Only compared with nights of the same metric.
        if let hrv = tonight.hrv, hrv > 0 {
            let values = baseline.filter { $0.hrvMetric == tonight.hrvMetric }.compactMap(\.hrv).filter { $0 > 0 }.map(log)
            let stats = RobustStats(values, minimumCount: r.minimumBaselineValues, minimumSD: r.hrvMinimumSD)
            if let stats { scores[.hrvLastNight] = (r.deviation.score(-stats.z(log(hrv))), hrv, exp(stats.center)) }
            readings[.hrv] = hrvReading(hrv, stats: stats)
        }

        let status = hrvStatus(for: day, inputs: inputs, segment: segment)
        if let status { scores[.hrvBalance] = (r.hrvBalance.score(status.delta), status.meanMs, status.baselineMs) }

        if let deviation = tonight.temperatureDeviation {
            scores[.temperature] = (r.temperature.score(abs(deviation)), deviation, 0)
            readings[.temperature] = temperatureReading(deviation)
        }

        if let value = tonight.respiratoryRate {
            let stats = RobustStats(baseline.compactMap(\.respiratoryRate), minimumCount: r.minimumBaselineValues,
                                    minimumSD: r.respiratoryRateMinimumSD, minimumSDFraction: r.respiratoryRateMinimumSDFraction)
            if let stats { scores[.respiratoryRate] = (r.deviation.score(stats.z(value)), value, stats.center) }
            readings[.respiratoryRate] = reading(.respiratoryRate, value: value, stats: stats, harmfulWhenHigh: true)
        }

        if let value = tonight.oxygenSaturation {
            let stats = RobustStats(baseline.compactMap(\.oxygenSaturation), minimumCount: r.minimumBaselineValues,
                                    minimumSD: r.oxygenSaturationMinimumSD)
            if let stats { scores[.oxygenSaturation] = (r.deviation.score(-stats.z(value)), value, stats.center) }
            readings[.oxygenSaturation] = reading(.oxygenSaturation, value: value, stats: stats, harmfulWhenHigh: false)
        }

        // Sleep (with its naps) against the dynamic need of this very night (DECISIONS.md, 1).
        let need = inputs.needs.need(for: day).totalHours
        let slept = inputs.needs.sleptHours(for: day) ?? tonight.sleepDuration / 3600
        scores[.sleep] = (r.sleep.score(slept - need), slept, need)

        let debt = inputs.needs.debtSeries(through: day)
        if debt.filter({ $0.sleptHours != nil }).count >= r.sleepBalanceMinimumNights, let after = debt.last?.debtHours {
            scores[.sleepBalance] = (r.sleepBalance.score(after), after, nil)
        }

        if let minutes = regularityMinutes(for: day, inputs: inputs) {
            scores[.sleepRegularity] = (r.sleepRegularity.score(minutes), minutes, nil)
        }

        let yesterday = day.adding(days: -1)
        if let exertion = inputs.exertions[yesterday] {
            let typical = (1...r.typicalExertionDays).compactMap { inputs.exertions[yesterday.adding(days: -$0)] }
            if typical.count >= r.minimumTypicalExertionDays {
                let usual = typical.reduce(0, +) / Double(typical.count)
                scores[.previousDayActivity] = (r.previousDayActivity.score(exertion - usual), exertion, usual)
            }
        }
        if let ratio = inputs.acwr[yesterday] {
            scores[.activityBalance] = (r.activityBalance.score(ratio), ratio, nil)
        }

        // Weighted mean over what is there.
        let reduced = segment.isBetaBlocker && medication.reduceRestingHeartRateWeight
        var weights = r.weights
        if reduced { weights[.restingHeartRate, default: 0] *= medication.config.betaBlockerRestingHeartRateFactor }
        let weighted = RecoveryContributor.allCases.filter { scores[$0] != nil && (weights[$0] ?? 0) > 0 }
        let weightSum = weighted.map { weights[$0]! }.reduce(0, +)
        guard weightSum > 0 else { return .noData }
        let contributors = weighted.map { contributor in
            let entry = scores[contributor]!
            return RecoveryContributorScore(contributor: contributor, score: entry.score, weight: weights[contributor]! / weightSum,
                                            value: entry.value, reference: entry.reference)
        }
        let mean = contributors.map { $0.weight * $0.score }.reduce(0, +)

        // Acute limit: a weighted mean must not average away a fever or a crashed night.
        var value = mean
        var limit: RecoveryLimit?
        for contributor in RecoveryContributor.allCases {
            guard let score = scores[contributor]?.score, let margin = r.margin(for: contributor) else { continue }
            if score + margin < value {
                value = score + margin
                limit = .acute(contributor, cap: value)
            }
        }
        let vitals = NightVitals(readings: readings)
        if vitals.harmfulCount >= 2 {
            let cap = vitals.harmfulCount >= 3 ? r.threeVitalsCap : r.twoVitalsCap
            if cap < value {
                value = cap
                limit = .vitals(count: vitals.harmfulCount, cap: cap)
            }
        }
        value = min(100, max(0, value))

        return .score(RecoveryScore(
            value: value, zone: RecoveryZone(score: value), uncappedValue: mean, contributors: contributors, limit: limit,
            vitals: vitals, hrvStatus: status, baselineNights: usable.count, sleepNeedHours: need, sleepDeltaHours: slept - need,
            isRestingHeartRateReduced: reduced
        ))
    }

    /// The HRV status of `day`: nights `day − 6 … day` with the metric of the newest of them, against the baseline
    /// of `day`. Also for days without a night of their own (the chart).
    public func hrvStatus(for day: LocalDate, inputs: RecoveryInputs, medication: MedicationSettings) -> HRVStatus? {
        hrvStatus(for: day, inputs: inputs, segment: medication.schedule.segment(on: day))
    }

    func hrvStatus(for day: LocalDate, inputs: RecoveryInputs, segment: PhaseSegment) -> HRVStatus? {
        let r = readiness
        let recent = (0..<r.hrvStatusNights).compactMap { offset -> NightlyRecovery? in
            let night = day.adding(days: -offset)
            guard segment.contains(night), let recovery = inputs.nights[night], let hrv = recovery.hrv, hrv > 0 else { return nil }
            return recovery
        }
        guard let metric = recent.first?.hrvMetric else { return nil }
        let window = recent.filter { $0.hrvMetric == metric }.compactMap(\.hrv).map(log)
        guard window.count >= r.hrvStatusMinimumNights else { return nil }
        let values = baseline(before: day, inputs: inputs, segment: segment)
            .filter { $0.hrvMetric == metric }.compactMap(\.hrv).filter { $0 > 0 }.map(log)
        guard let stats = RobustStats(values, minimumCount: r.minimumBaselineValues, minimumSD: r.hrvMinimumSD) else { return nil }
        let mean = window.reduce(0, +) / Double(window.count)
        let delta = (mean - stats.center) / stats.sd
        let state: HRVStatus.State = switch delta {
        case ..<r.hrvStatusLowDelta: .low
        case ..<(-r.hrvStatusBandSD): .unbalancedLow
        case r.hrvStatusBandSD...: .unbalancedHigh
        default: .balanced
        }
        return HRVStatus(day: day, meanMs: exp(mean), nights: window.count, baselineMs: exp(stats.center),
                         lowerMs: exp(stats.center - r.hrvStatusBandSD * stats.sd),
                         upperMs: exp(stats.center + r.hrvStatusBandSD * stats.sd), delta: delta, state: state)
    }

    /// Mean minutes the last `regularityNights` nights were off their usual sleep start and wake time (each half
    /// counts), every night against the medians of the nights before it. A multi-night measure, like the sleep
    /// regularity index.
    func regularityMinutes(for day: LocalDate, inputs: RecoveryInputs) -> Double? {
        let r = readiness
        let deviations = (0..<r.regularityNights).compactMap { offset -> Double? in
            let night = day.adding(days: -offset)
            guard let times = inputs.sleepTimes[night] else { return nil }
            let previous = (1...r.regularityBaselineNights).compactMap { inputs.sleepTimes[night.adding(days: -$0)] }
            guard previous.count >= r.regularityMinimumNights,
                  let start = median(previous.map(\.start)), let end = median(previous.map(\.end)) else { return nil }
            return (abs(times.start - start) + abs(times.end - end)) / 2
        }
        guard deviations.count >= r.regularityMinimumNights else { return nil }
        return deviations.reduce(0, +) / Double(deviations.count)
    }

    // MARK: Vitals band

    private func band(z: Double?) -> (z: Double?, outside: Bool) {
        guard let z else { return (nil, false) }
        return (min(3, max(-3, z)), abs(z) > readiness.vitalBandZ)
    }

    private func reading(_ vital: NightVital, value: Double, stats: RobustStats?, harmfulWhenHigh: Bool) -> NightVitalReading {
        let position = band(z: stats?.z(value))
        let width = readiness.vitalBandZ
        let harmful = position.outside && ((position.z ?? 0) > 0) == harmfulWhenHigh
        return NightVitalReading(vital: vital, value: value, center: stats?.center,
                                 lower: stats.map { $0.center - width * $0.sd }, upper: stats.map { $0.center + width * $0.sd },
                                 z: position.z, isOutside: position.outside, isHarmful: harmful)
    }

    private func hrvReading(_ hrv: Double, stats: RobustStats?) -> NightVitalReading {
        let position = band(z: stats?.z(log(hrv)))
        let width = readiness.vitalBandZ
        return NightVitalReading(vital: .hrv, value: hrv, center: stats.map { exp($0.center) },
                                 lower: stats.map { exp($0.center - width * $0.sd) }, upper: stats.map { exp($0.center + width * $0.sd) },
                                 z: position.z, isOutside: position.outside, isHarmful: position.outside && (position.z ?? 0) < 0)
    }

    /// Oura already reports the deviation from the personal baseline, so the band is fixed: ±0.6 °C, where the
    /// temperature score reaches 60. Both directions count.
    private func temperatureReading(_ deviation: Double) -> NightVitalReading {
        let width = readiness.vitalBandZ * readiness.temperatureDegreesPerZ
        let position = band(z: deviation / readiness.temperatureDegreesPerZ)
        return NightVitalReading(vital: .temperature, value: deviation, center: 0, lower: -width, upper: width,
                                 z: position.z, isOutside: position.outside, isHarmful: position.outside)
    }
}
