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

    public init(age: Int = 35, sex: BiologicalSex = .unspecified, maxHeartRateOverride: Double? = nil,
                restingHeartRateOverride: Double? = nil, sleepNeedHours: Double = 8) {
        self.age = age
        self.sex = sex
        self.maxHeartRateOverride = maxHeartRateOverride
        self.restingHeartRateOverride = restingHeartRateOverride
        self.sleepNeedHours = sleepNeedHours
    }

    public var estimatedMaxHeartRate: Double { 208 - 0.7 * Double(age) }
    public var maxHeartRate: Double { maxHeartRateOverride ?? estimatedMaxHeartRate }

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
    public static func estimate(from nights: [ResolvedNight], asOf day: LocalDate, days: Int = 30) -> Double? {
        let window = day.adding(days: -(days - 1))...day
        let values = nights
            .filter { window.contains($0.night) }
            .compactMap(\.recovery.lowestHeartRate)
            .sorted()
        guard !values.isEmpty else { return nil }
        let mid = values.count / 2
        return values.count.isMultiple(of: 2) ? (values[mid - 1] + values[mid]) / 2 : values[mid]
    }
}
