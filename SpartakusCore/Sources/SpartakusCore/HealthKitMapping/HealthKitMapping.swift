import Foundation

public struct HealthKitSourceInfo: Hashable, Sendable, Codable {
    public var bundleID: String
    public var productType: String?

    public init(bundleID: String, productType: String?) {
        self.bundleID = bundleID
        self.productType = productType
    }
}

public enum HealthKitSourceClassifier {
    public static func classify(_ info: HealthKitSourceInfo) -> DataSource {
        let bundle = info.bundleID.lowercased()
        if bundle.contains("ouraring") || bundle.contains(".oura") { return .ouraViaHealthKit }
        if bundle.contains("garmin") { return .garminViaHealthKit }
        if bundle.contains("whoop") { return .whoopViaHealthKit }
        if info.productType?.hasPrefix("Watch") == true { return .appleWatch }
        return .otherHealthKit
    }
}

public enum SleepStage: String, Sendable, Codable {
    case inBed
    case asleep
    case awake
}

public struct RawSleepSample: Hashable, Sendable {
    public var uuid: String
    public var start: Date
    public var end: Date
    public var stage: SleepStage
    public var source: HealthKitSourceInfo

    public init(uuid: String, start: Date, end: Date, stage: SleepStage, source: HealthKitSourceInfo) {
        self.uuid = uuid
        self.start = start
        self.end = end
        self.stage = stage
        self.source = source
    }
}

public struct RawQuantitySample: Hashable, Sendable {
    public var uuid: String
    public var start: Date
    public var value: Double
    public var source: HealthKitSourceInfo

    public init(uuid: String, start: Date, value: Double, source: HealthKitSourceInfo) {
        self.uuid = uuid
        self.start = start
        self.value = value
        self.source = source
    }
}

/// Builds one main sleep session per source and wake-up day from raw HealthKit sleep stages.
public struct SleepSessionBuilder: Sendable {
    public var maxGap: TimeInterval
    public var timeZone: TimeZone

    public init(maxGap: TimeInterval = 3600, timeZone: TimeZone = .current) {
        self.maxGap = maxGap
        self.timeZone = timeZone
    }

    /// `oxygenSaturation` as HealthKit stores it, a fraction (0.97); nights carry percent.
    public func nights(sleep: [RawSleepSample], hrv: [RawQuantitySample], restingHeartRate: [RawQuantitySample],
                       heartRate: [RawQuantitySample], respiratoryRate: [RawQuantitySample] = [],
                       oxygenSaturation: [RawQuantitySample] = []) -> [NightlyRecovery] {
        Dictionary(grouping: sleep, by: \.source).flatMap { source, samples in
            sessions(samples).compactMap { session -> NightlyRecovery? in
                session.isMain
                    ? night(for: session, source: source, hrv: hrv, restingHeartRate: restingHeartRate, heartRate: heartRate,
                            respiratoryRate: respiratoryRate, oxygenSaturation: oxygenSaturation)
                    : nap(session, source: source)
            }
        }
        .sorted { ($0.night, $0.ref) < ($1.night, $1.ref) }
    }

    struct Session {
        var start: Date
        var end: Date
        var asleep: TimeInterval
        var inBed: TimeInterval
        /// The main sleep of its wake-up day; the other sessions are naps.
        var isMain = false
    }

    /// A day's longest session is its night, unless it is short and ends in the daytime: then the day has only naps.
    public var minimumNightSeconds: TimeInterval = 3 * 3600
    public var minimumNapSeconds: TimeInterval = 10 * 60
    /// Local hours in which a short sleep ends when it is a nap: [10, 22).
    public var napEndHours = 10..<22

    func sessions(_ samples: [RawSleepSample]) -> [Session] {
        let asleep = merged(samples.filter { $0.stage == .asleep }.map { ($0.start, $0.end) })
        let inBed = merged(samples.filter { $0.stage != .awake }.map { ($0.start, $0.end) })

        var sessions: [Session] = []
        for interval in asleep {
            if var last = sessions.last, interval.0.timeIntervalSince(last.end) <= maxGap {
                last.end = max(last.end, interval.1)
                last.asleep += interval.1.timeIntervalSince(interval.0)
                sessions[sessions.count - 1] = last
            } else {
                sessions.append(Session(start: interval.0, end: interval.1, asleep: interval.1.timeIntervalSince(interval.0), inBed: 0))
            }
        }
        for index in sessions.indices {
            let window = (sessions[index].start.addingTimeInterval(-maxGap), sessions[index].end.addingTimeInterval(maxGap))
            let bed = inBed.filter { $0.1 > window.0 && $0.0 < window.1 }
            sessions[index].inBed = bed.map { $0.1.timeIntervalSince($0.0) }.reduce(0, +)
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return Dictionary(grouping: sessions) { LocalDate($0.end, in: timeZone) }
            .values.flatMap { day -> [Session] in
                var day = day
                if let index = day.indices.max(by: { day[$0].asleep < day[$1].asleep }) {
                    let longest = day[index]
                    let daytime = napEndHours.contains(calendar.component(.hour, from: longest.end))
                    day[index].isMain = longest.asleep >= minimumNightSeconds || !daytime
                }
                return day.filter { $0.isMain || $0.asleep >= minimumNapSeconds }
            }
            .sorted { $0.start < $1.start }
    }

    private func merged(_ intervals: [(Date, Date)]) -> [(Date, Date)] {
        var result: [(Date, Date)] = []
        for interval in intervals.sorted(by: { $0.0 < $1.0 }) {
            if let last = result.last, interval.0 <= last.1 {
                result[result.count - 1].1 = max(last.1, interval.1)
            } else {
                result.append(interval)
            }
        }
        return result
    }

    private func nap(_ session: Session, source: HealthKitSourceInfo) -> NightlyRecovery {
        let day = LocalDate(session.end, in: timeZone)
        return NightlyRecovery(
            ref: SourceRef(source: HealthKitSourceClassifier.classify(source),
                           recordID: "\(source.bundleID)|\(day)|nap|\(Int(session.start.timeIntervalSince1970))"),
            night: day, sleepStart: session.start, sleepEnd: session.end, sleepDuration: session.asleep,
            timeInBed: max(session.inBed, session.asleep), kind: .nap, sourceBundleID: source.bundleID
        )
    }

    private func night(for session: Session, source: HealthKitSourceInfo, hrv: [RawQuantitySample],
                       restingHeartRate: [RawQuantitySample], heartRate: [RawQuantitySample],
                       respiratoryRate: [RawQuantitySample], oxygenSaturation: [RawQuantitySample]) -> NightlyRecovery {
        let day = LocalDate(session.end, in: timeZone)
        let window = DateInterval(start: session.start, end: session.end.addingTimeInterval(1800))
        let inWindow = { (sample: RawQuantitySample) in window.contains(sample.start) }

        let hrvValues = preferSameSource(hrv.filter(inWindow), source).map(\.value)
        let sleepHR = preferSameSource(heartRate.filter(inWindow), source)
        let resting = restingHeartRate.filter { LocalDate($0.start, in: timeZone) == day }.map(\.value).min()
        func mean(_ samples: [RawQuantitySample]) -> Double? {
            let values = preferSameSource(samples.filter(inWindow), source).map(\.value).filter { $0 > 0 }
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }

        return NightlyRecovery(
            ref: SourceRef(source: HealthKitSourceClassifier.classify(source), recordID: "\(source.bundleID)|\(day)"),
            night: day, sleepStart: session.start, sleepEnd: session.end, sleepDuration: session.asleep,
            timeInBed: max(session.inBed, session.asleep),
            hrv: hrvValues.isEmpty ? nil : hrvValues.reduce(0, +) / Double(hrvValues.count),
            hrvMetric: .sdnn, hrvSeries: hrvValues,
            lowestHeartRate: lowestFiveMinuteAverage(sleepHR) ?? resting,
            averageHeartRate: sleepHR.isEmpty ? nil : sleepHR.map(\.value).reduce(0, +) / Double(sleepHR.count),
            respiratoryRate: mean(respiratoryRate), oxygenSaturation: mean(oxygenSaturation).map { $0 * 100 },
            sourceBundleID: source.bundleID
        )
    }

    private func preferSameSource(_ samples: [RawQuantitySample], _ source: HealthKitSourceInfo) -> [RawQuantitySample] {
        let same = samples.filter { $0.source.bundleID == source.bundleID }
        return (same.isEmpty ? samples : same).sorted { $0.start < $1.start }
    }

    private func lowestFiveMinuteAverage(_ samples: [RawQuantitySample]) -> Double? {
        let buckets = Dictionary(grouping: samples) { Int($0.start.timeIntervalSince1970 / 300) }
        return buckets.values.map { $0.map(\.value).reduce(0, +) / Double($0.count) }.min()
    }
}
