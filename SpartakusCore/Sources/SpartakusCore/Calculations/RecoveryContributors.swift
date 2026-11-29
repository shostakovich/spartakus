import Foundation

// MARK: Building blocks

public struct ScorePoint: Sendable, Hashable {
    public var x: Double
    public var score: Double

    public init(_ x: Double, _ score: Double) {
        self.x = x
        self.score = score
    }
}

/// Piecewise linear from anchor to anchor, flat beyond the first and the last. Explainable ("every 0.1 °C past
/// 0.3 costs 13 points") and testable at its anchors.
public struct ScoreCurve: Sendable, Hashable {
    /// Ascending x.
    public var points: [ScorePoint]

    public init(_ points: [(Double, Double)]) {
        self.points = points.map { ScorePoint($0.0, $0.1) }
    }

    public func score(_ x: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 100 }
        if x <= first.x { return first.score }
        if x >= last.x { return last.score }
        let upper = points.firstIndex { $0.x >= x }!
        let a = points[upper - 1], b = points[upper]
        return a.score + (b.score - a.score) * (x - a.x) / (b.x - a.x)
    }
}

/// Median and a spread that survives outliers: 1.4826 · MAD, but never below a floor. Integer heart rates often
/// have a MAD of 0 or 1, so the floor (absolute or a share of the median) carries the narrow cases.
public struct RobustStats: Sendable, Hashable {
    public var center: Double
    public var sd: Double
    public var count: Int

    public init?(_ values: [Double], minimumCount: Int, minimumSD: Double, minimumSDFraction: Double = 0) {
        guard values.count >= max(1, minimumCount), let center = median(values) else { return nil }
        let mad = median(values.map { abs($0 - center) }) ?? 0
        self.center = center
        self.count = values.count
        sd = max(minimumSD, minimumSDFraction * abs(center), 1.4826 * mad)
    }

    public func z(_ value: Double) -> Double { (value - center) / sd }
}

// MARK: Contributors

public enum RecoveryContributor: String, CaseIterable, Sendable, Hashable, Codable {
    case hrvBalance
    case restingHeartRate
    case hrvLastNight
    case temperature
    case respiratoryRate
    /// Weight 0: only the vitals band and the acute limit use it.
    case oxygenSaturation
    case sleep
    case sleepBalance
    case sleepRegularity
    case previousDayActivity
    case activityBalance

    public enum Group: String, CaseIterable, Sendable {
        case body
        case sleep
        case activity
    }

    public var group: Group {
        switch self {
        case .hrvBalance, .restingHeartRate, .hrvLastNight, .temperature, .respiratoryRate, .oxygenSaturation: .body
        case .sleep, .sleepBalance, .sleepRegularity: .sleep
        case .previousDayActivity, .activityBalance: .activity
        }
    }
}

/// Oura's levels.
public enum ContributorLevel: String, Sendable, Hashable, CaseIterable {
    case optimal
    case good
    case fair
    case payAttention

    public init(score: Double) {
        switch score {
        case 85...: self = .optimal
        case 70..<85: self = .good
        case 60..<70: self = .fair
        default: self = .payAttention
        }
    }
}

public struct RecoveryContributorScore: Hashable, Sendable {
    public var contributor: RecoveryContributor
    /// 0–100.
    public var score: Double
    /// Effective share of the total (after missing contributors dropped out and the rest was normalised).
    public var weight: Double
    /// Tonight's value in the contributor's unit: bpm, ms, °C, breaths/min, %, hours, hours of debt,
    /// minutes off the usual times, exertion, ACWR.
    public var value: Double
    /// What it was compared with in the same unit (baseline, need, usual exertion), if anything.
    public var reference: Double?

    public var level: ContributorLevel { ContributorLevel(score: score) }
    /// Points this contributor costs the weighted mean: all deductions add up to 100 − mean.
    public var deduction: Double { weight * (100 - score) }
}

/// Garmin-style HRV status: the mean of ln(HRV) over the last nights against the personal band
/// (baseline ± `hrvStatusBandSD` SD, Plews' smallest worthwhile change).
public struct HRVStatus: Hashable, Sendable {
    public enum State: String, Sendable, Hashable {
        case balanced
        case unbalancedHigh
        case unbalancedLow
        case low
    }

    public var day: LocalDate
    /// Geometric mean of the nights in the window, ms.
    public var meanMs: Double
    public var nights: Int
    public var baselineMs: Double
    public var lowerMs: Double
    public var upperMs: Double
    /// (mean ln − baseline ln) / SD.
    public var delta: Double
    public var state: State
}

public enum NightVital: String, CaseIterable, Sendable, Hashable {
    case heartRate
    case respiratoryRate
    case temperature
    case oxygenSaturation
    case hrv
}

/// One dot in the vitals band.
public struct NightVitalReading: Hashable, Sendable {
    public var vital: NightVital
    public var value: Double
    /// Personal normal range in the vital's unit; nil while the baseline is too short.
    public var center: Double?
    public var lower: Double?
    public var upper: Double?
    /// Position in the band, signed, clamped to ±3; the band is ±`vitalBandZ`. nil without baseline.
    public var z: Double?
    public var isOutside: Bool
    /// Outside in the direction that hurts (pulse, breathing or temperature up, oxygen or HRV down).
    public var isHarmful: Bool
}

public struct NightVitals: Hashable, Sendable {
    public enum Status: String, Sendable, Hashable {
        case normal
        case single
        case unusual
    }

    /// In `NightVital.allCases` order, only vitals measured tonight.
    public var readings: [NightVital: NightVitalReading]

    public var harmfulCount: Int { readings.values.filter(\.isHarmful).count }

    public var status: Status {
        switch harmfulCount {
        case 0: .normal
        case 1: .single
        default: .unusual
        }
    }

    public static let empty = NightVitals(readings: [:])
}

/// Why the total is lower than the weighted mean.
public enum RecoveryLimit: Hashable, Sendable {
    /// One acute contributor is so low that the mean must not average it away.
    case acute(RecoveryContributor, cap: Double)
    /// Several vitals outside their band at once.
    case vitals(count: Int, cap: Double)

    public var cap: Double {
        switch self {
        case let .acute(_, cap), let .vitals(_, cap): cap
        }
    }
}

// MARK: Config

/// All constants of the contributor model. Not persisted (like `SleepConfig`), so a changed default reaches
/// every device. DECISIONS.md, 4.
public struct ReadinessConfig: Sendable, Hashable {
    /// Sum 1. Missing contributors drop out and the rest is normalised.
    public var weights: [RecoveryContributor: Double] = [
        .hrvBalance: 0.22, .restingHeartRate: 0.20, .sleep: 0.14, .sleepBalance: 0.10, .hrvLastNight: 0.08,
        .temperature: 0.08, .previousDayActivity: 0.06, .sleepRegularity: 0.05, .activityBalance: 0.04,
        .respiratoryRate: 0.03, .oxygenSaturation: 0,
    ]

    /// Score over a "badness" z (positive = worse than usual). z 2 = 60: outside the personal band is "Achtung".
    public var deviation = ScoreCurve([(-1, 100), (0, 92), (1, 80), (2, 60), (3, 35), (4, 15), (5, 5)])
    /// Over the HRV status delta. The band ±0.5 SD scores ≥ 85; well above it drops a little (Garmin "unbalanced").
    public var hrvBalance = ScoreCurve([(-2, 15), (-1.5, 35), (-1, 60), (-0.5, 85), (-0.25, 100), (0.5, 100), (1, 90), (1.5, 80), (2, 75)])
    /// Over |deviation| °C.
    public var temperature = ScoreCurve([(0.3, 100), (0.6, 60), (0.9, 30), (1.2, 10), (1.5, 0)])
    /// Over slept − need, hours.
    public var sleep = ScoreCurve([(-5, 5), (-4, 15), (-3, 30), (-2, 52), (-1.5, 65), (-1, 78), (-0.5, 90), (0, 100)])
    /// Over the debt after the night, hours.
    public var sleepBalance = ScoreCurve([(0, 100), (1, 92), (2, 82), (4, 65), (6, 50), (8, 35), (12, 15)])
    /// Over the mean minutes off the usual sleep start and wake time.
    public var sleepRegularity = ScoreCurve([(20, 100), (45, 85), (60, 75), (90, 60), (120, 45), (180, 25)])
    /// Over yesterday's exertion − the usual exertion.
    public var previousDayActivity = ScoreCurve([(10, 100), (20, 90), (30, 78), (40, 65), (50, 52), (60, 40)])
    /// Over the ACWR of yesterday; same edges as `ACWRBand`.
    public var activityBalance = ScoreCurve([(0.5, 80), (0.8, 100), (1.3, 100), (1.5, 75), (2.0, 40), (2.5, 25)])

    /// Baseline values a single vital needs before it is scored.
    public var minimumBaselineValues = 7
    public var restingHeartRateMinimumSD = 1.5
    public var restingHeartRateMinimumSDFraction = 0.03
    /// ln units.
    public var hrvMinimumSD = 0.07
    public var respiratoryRateMinimumSD = 0.4
    public var respiratoryRateMinimumSDFraction = 0.03
    /// Percentage points.
    public var oxygenSaturationMinimumSD = 1.0

    public var hrvStatusNights = 7
    public var hrvStatusMinimumNights = 3
    public var hrvStatusBandSD = 0.5
    /// Below this delta the status is "low" instead of "unbalanced".
    public var hrvStatusLowDelta = -1.0
    /// Days of HRV status the chart shows.
    public var hrvStatusHistoryDays = 28

    /// Nights with data (of the debt window) before the debt is scored.
    public var sleepBalanceMinimumNights = 7
    /// Nights whose deviation is averaged, and nights before each that form its usual times.
    public var regularityNights = 7
    public var regularityBaselineNights = 14
    public var regularityMinimumNights = 3

    /// Days before yesterday that form the usual exertion.
    public var typicalExertionDays = 28
    public var minimumTypicalExertionDays = 14

    /// Half-width of the vitals band in z.
    public var vitalBandZ = 2.0
    /// °C per z in the vitals band: ±0.6 °C is the edge, where the temperature score reaches 60.
    public var temperatureDegreesPerZ = 0.3

    /// Total ≤ acute score + margin.
    public var acuteMargin = 35.0
    /// Larger for sleep: a half-synced night must not flash red.
    public var sleepMargin = 45.0
    public var twoVitalsCap = 69.0
    public var threeVitalsCap = 59.0

    public init() {}

    func margin(for contributor: RecoveryContributor) -> Double? {
        switch contributor {
        case .restingHeartRate, .hrvLastNight, .temperature, .respiratoryRate, .oxygenSaturation: acuteMargin
        case .sleep: sleepMargin
        default: nil
        }
    }
}
