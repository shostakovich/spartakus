import Foundation

/// All recovery weights in one place.
public struct RecoveryWeights: Codable, Sendable, Hashable {
    public var hrv = 0.5
    public var restingHeartRate = 0.3
    public var sleep = 0.2
    /// Combined-z penalty per °C of deviation beyond `temperatureTolerance`.
    public var temperaturePenaltyPerDegree = 2.0
    public var temperatureTolerance = 0.3
    /// One hour of sleep below need counts as -1 z.
    public var sleepHoursPerZ = 1.0
    /// Scales the combined z-score before it is mapped through the normal CDF.
    public var spread = 1.5

    public init() {}
}

public struct RecoveryConfig: Codable, Sendable, Hashable {
    public var baselineDays = 60
    public var calibrationNights = 14
    public var weights = RecoveryWeights()

    public init() {}
}

public enum RecoveryZone: String, Codable, Sendable {
    case green
    case yellow
    case red

    public init(score: Double) {
        switch score {
        case 67...: self = .green
        case 34..<67: self = .yellow
        default: self = .red
        }
    }
}

public struct RecoveryScore: Hashable, Sendable {
    public var value: Double
    public var zone: RecoveryZone
    public var hrvZ: Double?
    public var restingHeartRateZ: Double?
    public var sleepZ: Double?
    public var temperaturePenalty: Double
    public var hrvBaseline: Double?
    public var restingHeartRateBaseline: Double?
    /// The weights actually used (beta-blocker phases weigh resting HR less).
    public var weights: ComponentWeights = ComponentWeights(hrv: 0.5, restingHeartRate: 0.3, sleep: 0.2)
    /// Nights the baseline consists of (same phase, last `baselineDays`).
    public var baselineNights: Int = 0
    public var sleepDeltaHours: Double = 0
    public var temperatureDeviation: Double?
    /// The need the sleep component compared against (dynamic, see `SleepNeedCalculator`).
    public var sleepNeedHours: Double = 8
    /// `RecoveryWeights.spread` the score was mapped with.
    public var spread: Double = 1.5
}

public enum RecoveryResult: Hashable, Sendable {
    case noData
    case calibrating(nights: Int, required: Int)
    case score(RecoveryScore)

    public var score: RecoveryScore? {
        if case let .score(score) = self { score } else { nil }
    }
}

public struct RecoveryCalculator: Sendable {
    public var config: RecoveryConfig

    public init(config: RecoveryConfig = .init()) {
        self.config = config
    }

    /// The baseline only holds nights of the same medication phase, so after a change recovery calibrates again.
    /// Without phases this is the plain 60-day baseline. `sleepNeedHours` is the need of that very night
    /// (DECISIONS.md, 1).
    public func recovery(for day: LocalDate, nights: [ResolvedNight], sleepNeedHours: Double,
                         medication: MedicationSettings = .init()) -> RecoveryResult {
        guard let today = nights.first(where: { $0.night == day })?.recovery else { return .noData }
        let segment = medication.schedule.segment(on: day)
        let window = day.adding(days: -config.baselineDays)...day.adding(days: -1)
        let baseline = nights.map(\.recovery).filter { window.contains($0.night) && segment.contains($0.night) }
        let usable = baseline.filter { $0.hrv != nil || $0.lowestHeartRate != nil }
        guard usable.count >= config.calibrationNights else {
            return .calibrating(nights: usable.count, required: config.calibrationNights)
        }

        var weights = config.weights
        if segment.isBetaBlocker && medication.reduceRestingHeartRateWeight {
            let reduced = medication.config.betaBlockerWeights
            weights.hrv = reduced.hrv
            weights.restingHeartRate = reduced.restingHeartRate
            weights.sleep = reduced.sleep
        }
        let hrvStats = today.hrv.flatMap { _ in
            Stats(baseline.filter { $0.hrvMetric == today.hrvMetric }.compactMap(\.hrv).filter { $0 > 0 }.map(log), minimumSD: 0.05)
        }
        let hrvZ = both(today.hrv, hrvStats).map { value, stats in clampZ((log(value) - stats.mean) / stats.sd) }

        let rhrStats = Stats(baseline.compactMap(\.lowestHeartRate), minimumSD: 1)
        let rhrZ = both(today.lowestHeartRate, rhrStats).map { value, stats in clampZ(-(value - stats.mean) / stats.sd) }

        let sleepDeltaHours = today.sleepDuration / 3600 - sleepNeedHours
        let sleepZ = min(1, max(-3, sleepDeltaHours / weights.sleepHoursPerZ))

        let components: [(Double?, Double)] = [(hrvZ, weights.hrv), (rhrZ, weights.restingHeartRate), (sleepZ, weights.sleep)]
        let available = components.compactMap { z, w in z.map { ($0, w) } }
        let weightSum = available.map(\.1).reduce(0, +)
        guard weightSum > 0 else { return .noData }
        let combined = available.map { $0.0 * $0.1 }.reduce(0, +) / weightSum

        let deviation = abs(today.temperatureDeviation ?? 0)
        let penalty = max(0, deviation - weights.temperatureTolerance) * weights.temperaturePenaltyPerDegree

        let value = 100 * normalCDF((combined - penalty) * weights.spread)
        return .score(RecoveryScore(
            value: value, zone: RecoveryZone(score: value),
            hrvZ: hrvZ, restingHeartRateZ: rhrZ, sleepZ: sleepZ, temperaturePenalty: penalty,
            hrvBaseline: hrvStats.map { exp($0.mean) }, restingHeartRateBaseline: rhrStats?.mean,
            weights: ComponentWeights(hrv: weights.hrv, restingHeartRate: weights.restingHeartRate, sleep: weights.sleep),
            baselineNights: usable.count, sleepDeltaHours: sleepDeltaHours, temperatureDeviation: today.temperatureDeviation,
            sleepNeedHours: sleepNeedHours, spread: weights.spread
        ))
    }

    private func clampZ(_ z: Double) -> Double { min(3, max(-3, z)) }

    private func normalCDF(_ x: Double) -> Double { 0.5 * (1 + erf(x / 2.squareRoot())) }
}

struct Stats {
    let mean: Double
    let sd: Double

    init?(_ values: [Double], minimumSD: Double) {
        guard values.count >= 3 else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count - 1)
        self.mean = mean
        sd = max(minimumSD, variance.squareRoot())
    }
}

private func both<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}

/// The one thing worth a sentence under the rings, if anything stands out.
public enum RecoveryNotice: Hashable, Sendable {
    case temperature(deviation: Double)
    case shortSleep(hoursBelowNeed: Double)
    case lowHRV
    case highRestingHeartRate
}

extension RecoveryScore {
    public var notice: RecoveryNotice? {
        if temperaturePenalty > 0, let temperatureDeviation { return .temperature(deviation: temperatureDeviation) }
        if sleepDeltaHours <= -1 { return .shortSleep(hoursBelowNeed: -sleepDeltaHours) }
        if let hrvZ, hrvZ <= -1.5 { return .lowHRV }
        if let restingHeartRateZ, restingHeartRateZ <= -1.5, weights.restingHeartRate >= 0.2 { return .highRestingHeartRate }
        return nil
    }
}

// MARK: Breakdown in points

public enum RecoveryComponent: String, Hashable, Sendable, CaseIterable {
    case hrv
    case restingHeartRate
    case sleep
    case temperature
}

/// Recovery as "normal 50" plus points per component, e.g. 50 + 16 + 4 − 12 = 58.
public struct RecoveryBreakdown: Hashable, Sendable {
    public struct Part: Hashable, Sendable {
        public var component: RecoveryComponent
        /// Rounded so that all parts add up to `total − 50`.
        public var points: Int
        public var exactPoints: Double
        /// nil for the temperature penalty.
        public var weight: Double?
    }

    public static let normal = 50
    /// The rounded recovery.
    public var total: Int
    /// HRV, resting HR, sleep (each only when it has a value), temperature only when it costs points.
    public var parts: [Part]

    public func part(_ component: RecoveryComponent) -> Part? { parts.first { $0.component == component } }
}

extension RecoveryScore {
    /// Splits (recovery − 50) across the components in proportion to their weighted z. The score is
    /// `100 · Φ(spread · x)` with `x = Σ wᵢzᵢ / Σ wᵢ − penalty`, so each component gets `(value − 50) · cᵢ / x`;
    /// near x = 0 the slope of that curve is used, which keeps the split stable.
    public var breakdown: RecoveryBreakdown {
        let components: [(RecoveryComponent, Double?, Double)] = [
            (.hrv, hrvZ, weights.hrv), (.restingHeartRate, restingHeartRateZ, weights.restingHeartRate), (.sleep, sleepZ, weights.sleep),
        ]
        let available = components.compactMap { component, z, weight in z.map { (component, $0, weight) } }
        let weightSum = available.map(\.2).reduce(0, +)
        var contributions = available.map { ($0.0, weightSum > 0 ? $0.1 * $0.2 / weightSum : 0, Optional($0.2)) }
        if temperaturePenalty > 0 { contributions.append((.temperature, -temperaturePenalty, nil)) }
        let x = contributions.map(\.1).reduce(0, +)
        let slopeAtZero = 100 * spread / (2 * Double.pi).squareRoot()
        let factor = abs(x) > 1e-6 ? (value - 50) / x : slopeAtZero
        let exact = contributions.map { ($0.0, $0.1 * factor, $0.2) }

        let total = Int(value.rounded())
        let target = total - RecoveryBreakdown.normal
        // Largest remainder: round towards zero, then hand out the missing points by the biggest remainders.
        var points = exact.map { Int($0.1.rounded(.towardZero)) }
        var missing = target - points.reduce(0, +)
        let order = exact.indices.sorted { lhs, rhs in
            let a = exact[lhs].1 - Double(points[lhs]), b = exact[rhs].1 - Double(points[rhs])
            return missing > 0 ? a > b : a < b
        }
        var index = 0
        while missing != 0, !order.isEmpty {
            points[order[index % order.count]] += missing > 0 ? 1 : -1
            missing += missing > 0 ? -1 : 1
            index += 1
        }
        return RecoveryBreakdown(total: total, parts: exact.enumerated().map { offset, entry in
            RecoveryBreakdown.Part(component: entry.0, points: points[offset], exactPoints: entry.1, weight: entry.2)
        })
    }
}
