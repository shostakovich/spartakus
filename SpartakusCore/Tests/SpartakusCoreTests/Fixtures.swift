import Foundation
@testable import SpartakusCore

enum Fixtures {
    static let berlin = TimeZone(identifier: "Europe/Berlin")!
    static let utc = TimeZone(identifier: "UTC")!

    static func date(_ iso: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: iso)!
    }

    static func workout(
        _ source: DataSource, _ id: String, _ name: String,
        _ start: String, _ end: String, timeZone: String? = nil
    ) -> Workout {
        Workout(
            ref: SourceRef(source: source, recordID: id), activityName: name,
            start: date(start), end: date(end), timeZoneIdentifier: timeZone
        )
    }

    static func hr(_ source: DataSource, _ id: String, _ iso: String, _ bpm: Double, _ context: HeartRateContext = .allDay) -> HeartRateSample {
        HeartRateSample(ref: SourceRef(source: source, recordID: id), timestamp: date(iso), bpm: bpm, context: context)
    }

    static func night(
        _ source: DataSource, _ day: String, hrv: Double? = 50, metric: HRVMetric = .rmssd,
        lowestHR: Double? = 50, sleepHours: Double = 8, temperature: Double? = nil,
        respiratoryRate: Double? = nil, spo2: Double? = nil
    ) -> NightlyRecovery {
        let night = LocalDate(isoString: day)!
        let end = night.startDate(in: berlin).addingTimeInterval(7 * 3600)
        return NightlyRecovery(
            ref: SourceRef(source: source, recordID: "\(source.rawValue)-\(day)"), night: night,
            sleepStart: end.addingTimeInterval(-sleepHours * 3600 - 1800), sleepEnd: end,
            sleepDuration: sleepHours * 3600, hrv: hrv, hrvMetric: metric,
            lowestHeartRate: lowestHR, temperatureDeviation: temperature,
            respiratoryRate: respiratoryRate, oxygenSaturation: spo2
        )
    }
}
