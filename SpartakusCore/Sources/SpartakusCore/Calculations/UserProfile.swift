import Foundation

public enum BiologicalSex: String, Codable, Sendable, CaseIterable {
    case female
    case male
    case unspecified
}

public struct UserProfile: Codable, Sendable, Hashable {
    public var age: Int
    public var sex: BiologicalSex
    public var maxHeartRateOverride: Double?
    public var restingHeartRateOverride: Double?
    public var sleepNeedHours: Double
    /// Outside medication phases. Settings saved before this field existed: manual when an override is set.
    public var maxHeartRateSource: MaxHeartRateSource

    public init(age: Int = 35, sex: BiologicalSex = .unspecified, maxHeartRateOverride: Double? = nil,
                restingHeartRateOverride: Double? = nil, sleepNeedHours: Double = 8, maxHeartRateSource: MaxHeartRateSource? = nil) {
        self.age = age
        self.sex = sex
        self.maxHeartRateOverride = maxHeartRateOverride
        self.restingHeartRateOverride = restingHeartRateOverride
        self.sleepNeedHours = sleepNeedHours
        self.maxHeartRateSource = maxHeartRateSource ?? (maxHeartRateOverride == nil ? .formula : .manual)
    }

    enum CodingKeys: String, CodingKey {
        case age, sex, maxHeartRateOverride, restingHeartRateOverride, sleepNeedHours, maxHeartRateSource
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            age: try container.decode(Int.self, forKey: .age),
            sex: try container.decode(BiologicalSex.self, forKey: .sex),
            maxHeartRateOverride: try container.decodeIfPresent(Double.self, forKey: .maxHeartRateOverride),
            restingHeartRateOverride: try container.decodeIfPresent(Double.self, forKey: .restingHeartRateOverride),
            sleepNeedHours: try container.decode(Double.self, forKey: .sleepNeedHours),
            maxHeartRateSource: try container.decodeIfPresent(MaxHeartRateSource.self, forKey: .maxHeartRateSource)
        )
    }

    public var estimatedMaxHeartRate: Double { 208 - 0.7 * Double(age) }
    /// Without workout estimate (see `PhaseBoundsResolver` for that).
    public var maxHeartRate: Double {
        maxHeartRateSource == .formula ? estimatedMaxHeartRate : (maxHeartRateOverride ?? estimatedMaxHeartRate)
    }

    public func heartRateBounds(baselineResting: Double?) -> HeartRateBounds {
        HeartRateBounds(max: maxHeartRate, resting: restingHeartRateOverride ?? baselineResting ?? 60)
    }
}

public struct HeartRateBounds: Sendable, Hashable {
    public var max: Double
    public var resting: Double

    public init(max: Double, resting: Double) {
        self.max = max
        self.resting = Swift.min(resting, max - 1)
    }

    public func reserveFraction(_ bpm: Double) -> Double {
        Swift.min(1, Swift.max(0, (bpm - resting) / (max - resting)))
    }

    public func bpm(atReserveFraction fraction: Double) -> Double {
        resting + fraction * (max - resting)
    }
}

public enum RestingHeartRateBaseline {
    /// Median of nightly lowest heart rate over the last `days` nights before (and including) `day`.
    /// Only nights of `segment` count, so a medication change starts a new baseline.
    public static func estimate(from nights: [ResolvedNight], asOf day: LocalDate, in segment: PhaseSegment = .unbounded,
                                days: Int = 30) -> Double? {
        median(self.nights(from: nights, asOf: day, in: segment, days: days))
    }

    static func nights(from nights: [ResolvedNight], asOf day: LocalDate, in segment: PhaseSegment, days: Int = 30) -> [Double] {
        let window = day.adding(days: -(days - 1))...day
        return nights
            .filter { window.contains($0.night) && segment.contains($0.night) }
            .compactMap(\.recovery.lowestHeartRate)
    }
}
