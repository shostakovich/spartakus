import Foundation

public struct Workout: Identifiable, Hashable, Codable, Sendable {
    public var ref: SourceRef
    public var activityName: String
    /// Drives dedup; stays as each source set it even when `activityType` is known.
    public var category: ActivityCategory
    /// nil in records stored before sports had keys; `sport` falls back to the name then.
    public var activityType: ActivityType?
    public var start: Date
    public var end: Date
    public var timeZoneIdentifier: String?
    public var energyKcal: Double?
    public var distanceMeters: Double?
    /// Time the source counted as active, without pauses.
    public var activeDuration: TimeInterval?
    /// Whether the recording has a GPS track; nil when unknown.
    public var hasRoute: Bool?
    public var isIndoor: Bool?
    /// Start of the track, rounded to two decimals (about 1 km).
    public var startLatitude: Double?
    public var startLongitude: Double?
    public var sourceBundleID: String?

    public init(
        ref: SourceRef, activityName: String, category: ActivityCategory? = nil, activityType: ActivityType? = nil,
        start: Date, end: Date, timeZoneIdentifier: String? = nil,
        energyKcal: Double? = nil, distanceMeters: Double? = nil, activeDuration: TimeInterval? = nil,
        hasRoute: Bool? = nil, isIndoor: Bool? = nil, startLatitude: Double? = nil, startLongitude: Double? = nil,
        sourceBundleID: String? = nil
    ) {
        self.ref = ref
        self.activityName = activityName
        self.category = category ?? .fromName(activityName)
        self.activityType = activityType
        self.start = start
        self.end = max(end, start)
        self.timeZoneIdentifier = timeZoneIdentifier
        self.energyKcal = energyKcal
        self.distanceMeters = distanceMeters
        self.activeDuration = activeDuration
        self.hasRoute = hasRoute
        self.isIndoor = isIndoor
        self.startLatitude = startLatitude.map(Self.roundedCoordinate)
        self.startLongitude = startLongitude.map(Self.roundedCoordinate)
        self.sourceBundleID = sourceBundleID
    }

    private static func roundedCoordinate(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }

    public var sport: ActivityType { activityType ?? .fromName(activityName) }
    public var id: SourceRef { ref }
    public var source: DataSource { ref.source }
    public var duration: TimeInterval { end.timeIntervalSince(start) }
    public var interval: DateInterval { DateInterval(start: start, end: end) }

    public func localDay(fallback: TimeZone) -> LocalDate {
        let zone = timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? fallback
        return LocalDate(start, in: zone)
    }
}

public enum HeartRateContext: String, Codable, Sendable, Hashable {
    case workout
    case allDay
    case rest
}

public struct HeartRateSample: Hashable, Codable, Sendable {
    public var ref: SourceRef
    public var timestamp: Date
    public var bpm: Double
    public var context: HeartRateContext
    public var sourceBundleID: String?

    public init(ref: SourceRef, timestamp: Date, bpm: Double, context: HeartRateContext = .allDay, sourceBundleID: String? = nil) {
        self.ref = ref
        self.timestamp = timestamp
        self.bpm = bpm
        self.context = context
        self.sourceBundleID = sourceBundleID
    }

    public var source: DataSource { ref.source }
}

public enum HRVMetric: String, Codable, Sendable, Hashable {
    case rmssd
    case sdnn
}

/// Main sleep is the default (nil), so payloads of older versions decode as main sleeps.
public enum SleepKind: String, Codable, Sendable, Hashable {
    case nap
}

public struct NightlyRecovery: Hashable, Codable, Sendable {
    public var ref: SourceRef
    public var night: LocalDate
    public var sleepStart: Date
    public var sleepEnd: Date
    public var sleepDuration: TimeInterval
    public var timeInBed: TimeInterval?
    public var hrv: Double?
    public var hrvMetric: HRVMetric
    public var hrvSeries: [Double]
    public var lowestHeartRate: Double?
    public var averageHeartRate: Double?
    public var temperatureDeviation: Double?
    /// Mean breaths per minute while asleep.
    public var respiratoryRate: Double?
    /// Mean blood oxygen while asleep, in percent (0–100).
    public var oxygenSaturation: Double?
    /// nil = the main sleep of the night; `.nap` = a shorter sleep apart from it (counts toward need and debt).
    public var kind: SleepKind?
    public var sourceBundleID: String?

    public init(
        ref: SourceRef, night: LocalDate, sleepStart: Date, sleepEnd: Date, sleepDuration: TimeInterval,
        timeInBed: TimeInterval? = nil, hrv: Double? = nil, hrvMetric: HRVMetric = .rmssd, hrvSeries: [Double] = [],
        lowestHeartRate: Double? = nil, averageHeartRate: Double? = nil, temperatureDeviation: Double? = nil,
        respiratoryRate: Double? = nil, oxygenSaturation: Double? = nil, kind: SleepKind? = nil, sourceBundleID: String? = nil
    ) {
        self.ref = ref
        self.night = night
        self.sleepStart = sleepStart
        self.sleepEnd = sleepEnd
        self.sleepDuration = sleepDuration
        self.timeInBed = timeInBed
        self.hrv = hrv
        self.hrvMetric = hrvMetric
        self.hrvSeries = hrvSeries
        self.lowestHeartRate = lowestHeartRate
        self.averageHeartRate = averageHeartRate
        self.temperatureDeviation = temperatureDeviation
        self.respiratoryRate = respiratoryRate
        self.oxygenSaturation = oxygenSaturation
        self.kind = kind
        self.sourceBundleID = sourceBundleID
    }

    public var source: DataSource { ref.source }
    public var isNap: Bool { kind == .nap }
}

public struct DailyActivity: Hashable, Codable, Sendable {
    public var ref: SourceRef
    public var day: LocalDate
    public var activeEnergyKcal: Double?
    public var steps: Int?

    public init(ref: SourceRef, day: LocalDate, activeEnergyKcal: Double?, steps: Int? = nil) {
        self.ref = ref
        self.day = day
        self.activeEnergyKcal = activeEnergyKcal
        self.steps = steps
    }
}

/// A mindfulness session (HealthKit `mindfulSession`), for the Meditation auto tag.
public struct MindfulSession: Hashable, Codable, Sendable {
    public var ref: SourceRef
    public var start: Date
    public var end: Date
    /// Local day of the start.
    public var day: LocalDate
    public var sourceBundleID: String?

    public init(ref: SourceRef, start: Date, end: Date, day: LocalDate, sourceBundleID: String? = nil) {
        self.ref = ref
        self.start = start
        self.end = max(end, start)
        self.day = day
        self.sourceBundleID = sourceBundleID
    }

    public var source: DataSource { ref.source }
    public var minutes: Double { end.timeIntervalSince(start) / 60 }
}

/// Time in daylight the Apple Watch measured (HealthKit `timeInDaylight`) over one interval.
public struct DaylightSample: Hashable, Codable, Sendable {
    public var ref: SourceRef
    public var start: Date
    public var end: Date
    public var minutes: Double
    /// Local day of the start.
    public var day: LocalDate
    public var sourceBundleID: String?

    public init(ref: SourceRef, start: Date, end: Date, minutes: Double, day: LocalDate, sourceBundleID: String? = nil) {
        self.ref = ref
        self.start = start
        self.end = max(end, start)
        self.minutes = minutes
        self.day = day
        self.sourceBundleID = sourceBundleID
    }

    public var source: DataSource { ref.source }
}

public enum VitalKind: String, Codable, Sendable, CaseIterable {
    /// HealthKit `walkingHeartRateAverage`, bpm.
    case walkingHeartRate
    /// HealthKit `heartRateRecoveryOneMinute`: drop in bpm one minute after exercise (positive).
    case heartRateRecovery
    /// HealthKit `vo2Max`, ml/(kg·min).
    case vo2Max
}

/// A single slow-moving value (a few per day at most), used for trends.
public struct VitalSample: Hashable, Codable, Sendable {
    public var ref: SourceRef
    public var kind: VitalKind
    public var date: Date
    public var day: LocalDate
    public var value: Double
    public var sourceBundleID: String?

    public init(ref: SourceRef, kind: VitalKind, date: Date, day: LocalDate, value: Double, sourceBundleID: String? = nil) {
        self.ref = ref
        self.kind = kind
        self.date = date
        self.day = day
        self.value = value
        self.sourceBundleID = sourceBundleID
    }

    public var source: DataSource { ref.source }
}
