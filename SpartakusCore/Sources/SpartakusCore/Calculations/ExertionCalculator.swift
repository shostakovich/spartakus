import Foundation

public struct ExertionScale: Codable, Sendable, Hashable {
    public static let maximum = 100.0
    public var k: Double

    /// By default a TRIMP of 250 gives 6/7 of the maximum.
    public init(k: Double = 250 / log(7)) {
        self.k = k
    }

    public func exertion(fromTRIMP trimp: Double) -> Double {
        Self.maximum * (1 - exp(-max(0, trimp) / k))
    }

    public func trimp(forExertion exertion: Double) -> Double {
        let clamped = min(max(0, exertion), Self.maximum - 0.05)
        return -k * log(1 - clamped / Self.maximum)
    }
}

public struct TRIMPConfig: Codable, Sendable, Hashable {
    /// Minutes below this fraction of heart-rate reserve contribute nothing, so resting and sleep do not add up.
    public var minimumReserveFraction: Double
    /// A sample is held until the next one, but at most this long.
    public var maxGapFill: TimeInterval

    public init(minimumReserveFraction: Double = 0.15, maxGapFill: TimeInterval = 600) {
        self.minimumReserveFraction = minimumReserveFraction
        self.maxGapFill = maxGapFill
    }
}

public struct DayExertion: Hashable, Sendable, Codable {
    public var day: LocalDate
    public var trimp: Double
    public var exertion: Double
    public var coveredMinutes: Double
}

public struct WorkoutExertion: Hashable, Sendable, Codable {
    public var trimp: Double
    public var exertion: Double
    public var averageHeartRate: Double?
    /// The highest value the exertion was computed from (a minute mean or a sample); shown, but not the peak.
    public var maxHeartRate: Double?
    public var secondsInZone: [Int: TimeInterval]
    /// The held peak of the training (`WorkoutPeakFinder`), the input of the max heart rate estimate; nil without
    /// a fine source.
    public var peak: Double? = nil
}

public struct ExertionCalculator: Sendable {
    public var bounds: HeartRateBounds
    public var sex: BiologicalSex
    public var scale: ExertionScale
    public var config: TRIMPConfig

    public init(bounds: HeartRateBounds, sex: BiologicalSex = .unspecified, scale: ExertionScale = .init(), config: TRIMPConfig = .init()) {
        self.bounds = bounds
        self.sex = sex
        self.scale = scale
        self.config = config
    }

    private var coefficients: (a: Double, b: Double) {
        switch sex {
        case .male: (0.64, 1.92)
        case .female: (0.86, 1.67)
        case .unspecified: (0.75, 1.795)
        }
    }

    /// Banister TRIMP for one minute at `bpm`.
    public func trimpPerMinute(bpm: Double) -> Double {
        let reserve = bounds.reserveFraction(bpm)
        guard reserve >= config.minimumReserveFraction else { return 0 }
        return reserve * coefficients.a * exp(coefficients.b * reserve)
    }

    public func trimp(_ minutes: [HeartRateMinute], in interval: DateInterval) -> (trimp: Double, covered: TimeInterval) {
        var total = 0.0
        var covered = 0.0
        for segment in segments(minutes, in: interval) {
            total += trimpPerMinute(bpm: segment.bpm) * segment.duration / 60
            covered += segment.duration
        }
        return (total, covered)
    }

    public func dayExertion(_ minutes: [HeartRateMinute], day: LocalDate, timeZone: TimeZone) -> DayExertion {
        let result = trimp(minutes, in: day.interval(in: timeZone))
        return DayExertion(day: day, trimp: result.trimp, exertion: scale.exertion(fromTRIMP: result.trimp), coveredMinutes: result.covered / 60)
    }

    public func workoutExertion(_ workout: Workout, minutes: [HeartRateMinute]) -> WorkoutExertion {
        workoutExertion(over: workout.interval, minutes: minutes)
    }

    public func workoutExertion(over interval: DateInterval, minutes: [HeartRateMinute]) -> WorkoutExertion {
        let parts = segments(minutes, in: interval)
        let zones = HeartRateZones(maxHeartRate: bounds.max)
        var zoneSeconds: [Int: TimeInterval] = [:]
        var total = 0.0, weighted = 0.0, duration = 0.0
        for segment in parts {
            total += trimpPerMinute(bpm: segment.bpm) * segment.duration / 60
            weighted += segment.bpm * segment.duration
            duration += segment.duration
            zoneSeconds[zones.zone(for: segment.bpm), default: 0] += segment.duration
        }
        return WorkoutExertion(
            trimp: total, exertion: scale.exertion(fromTRIMP: total),
            averageHeartRate: duration > 0 ? weighted / duration : nil,
            maxHeartRate: parts.map(\.bpm).max(),
            secondsInZone: zoneSeconds
        )
    }

    struct Segment {
        let bpm: Double
        let duration: TimeInterval
    }

    func segments(_ minutes: [HeartRateMinute], in interval: DateInterval) -> [Segment] {
        let sorted = minutes.sorted { $0.start < $1.start }
        var result: [Segment] = []
        for (index, minute) in sorted.enumerated() {
            let next = index + 1 < sorted.count ? sorted[index + 1].start : Date.distantFuture
            let holdEnd = min(next, minute.start.addingTimeInterval(max(60, config.maxGapFill)))
            let start = max(minute.start, interval.start)
            let end = min(holdEnd, interval.end)
            if end > start { result.append(Segment(bpm: minute.bpm, duration: end.timeIntervalSince(start))) }
        }
        return result
    }
}

public struct HeartRateZones: Sendable, Hashable {
    public var maxHeartRate: Double
    public static let lowerBounds = [0.5, 0.6, 0.7, 0.8, 0.9]

    public init(maxHeartRate: Double) {
        self.maxHeartRate = maxHeartRate
    }

    /// 0 below zone 1, otherwise 1...5 by percentage of max heart rate.
    public func zone(for bpm: Double) -> Int {
        let fraction = bpm / maxHeartRate
        return Self.lowerBounds.lastIndex { fraction >= $0 }.map { $0 + 1 } ?? 0
    }

    public func range(of zone: Int) -> ClosedRange<Double> {
        let lower = Self.lowerBounds[zone - 1] * maxHeartRate
        let upper = zone < 5 ? Self.lowerBounds[zone] * maxHeartRate : maxHeartRate
        return lower...upper
    }
}
