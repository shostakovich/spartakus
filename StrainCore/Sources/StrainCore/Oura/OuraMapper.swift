import Foundation

public enum OuraMapper {
    static let bundleID = "com.ouraring.api"

    /// A sleep shorter than this is never the main sleep of a night unless Oura calls it `long_sleep`.
    static let minimumNightSeconds = 3.0 * 3600

    /// One main sleep per day (Oura's `long_sleep`, else the longest sleep of at least 3 h) plus the other sleeps
    /// of the day as naps. `rest` periods are not sleep and are left out.
    public static func nights(sleeps: [OuraSleep], readiness: [OuraDailyReadiness], spo2: [OuraDailySpO2] = []) -> [NightlyRecovery] {
        let temperatureByDay = Dictionary(readiness.compactMap { r in r.temperatureDeviation.map { (r.day, $0) } }, uniquingKeysWith: { a, _ in a })
        let spo2ByDay = Dictionary(spo2.compactMap { s in s.spo2Percentage?.average.map { (s.day, $0) } }.filter { $0.1 > 0 },
                                   uniquingKeysWith: { a, _ in a })
        let candidates = sleeps.filter { $0.type != "deleted" && $0.type != "rest" }
        return Dictionary(grouping: candidates, by: \.day).flatMap { day, sleeps -> [NightlyRecovery] in
            guard let night = LocalDate(isoString: day) else { return [] }
            let ranked = sleeps.sorted { a, b in
                let keyA = (a.type == "long_sleep" ? 1 : 0, a.totalSleepDuration ?? 0, a.id)
                let keyB = (b.type == "long_sleep" ? 1 : 0, b.totalSleepDuration ?? 0, b.id)
                return keyA > keyB
            }
            let main = ranked.first { $0.type == "long_sleep" || ($0.totalSleepDuration ?? 0) >= minimumNightSeconds }
            return ranked.compactMap { sleep -> NightlyRecovery? in
                guard let start = ISODate.parse(sleep.bedtimeStart), let end = ISODate.parse(sleep.bedtimeEnd) else { return nil }
                let duration = sleep.totalSleepDuration ?? end.timeIntervalSince(start)
                guard sleep.id == main?.id else {
                    return duration > 0 ? NightlyRecovery(
                        ref: SourceRef(source: .ouraAPI, recordID: sleep.id), night: night, sleepStart: start, sleepEnd: end,
                        sleepDuration: duration, timeInBed: sleep.timeInBed, kind: .nap, sourceBundleID: bundleID
                    ) : nil
                }
                return NightlyRecovery(
                    ref: SourceRef(source: .ouraAPI, recordID: sleep.id), night: night,
                    sleepStart: start, sleepEnd: end, sleepDuration: duration,
                    timeInBed: sleep.timeInBed, hrv: sleep.averageHrv, hrvMetric: .rmssd,
                    hrvSeries: (sleep.hrv?.items ?? []).compactMap { $0 },
                    lowestHeartRate: sleep.lowestHeartRate, averageHeartRate: sleep.averageHeartRate,
                    temperatureDeviation: temperatureByDay[day] ?? sleep.readiness?.temperatureDeviation,
                    respiratoryRate: sleep.averageBreath.flatMap { $0 > 0 ? $0 : nil }, oxygenSaturation: spo2ByDay[day],
                    sourceBundleID: bundleID
                )
            }
        }
        .sorted { ($0.night, $0.isNap ? 1 : 0, $0.sleepStart) < ($1.night, $1.isNap ? 1 : 0, $1.sleepStart) }
    }

    public static func workouts(_ workouts: [OuraWorkout]) -> [Workout] {
        workouts.compactMap { workout in
            guard let start = ISODate.parse(workout.startDatetime), let end = ISODate.parse(workout.endDatetime) else { return nil }
            return Workout(
                ref: SourceRef(source: .ouraAPI, recordID: workout.id),
                activityName: workout.activity, activityType: .fromName(workout.activity), start: start, end: end,
                timeZoneIdentifier: ISODate.timeZone(workout.startDatetime)?.identifier,
                energyKcal: workout.calories, distanceMeters: workout.distance,
                isIndoor: ActivityType.isIndoorName(workout.activity), sourceBundleID: bundleID
            )
        }
    }

    public static func heartRates(_ samples: [OuraHeartRate]) -> [HeartRateSample] {
        samples.compactMap { sample in
            guard let timestamp = ISODate.parse(sample.timestamp) else { return nil }
            let context: HeartRateContext = switch sample.source {
            case "workout": .workout
            case "sleep", "rest": .rest
            default: .allDay
            }
            return HeartRateSample(
                ref: SourceRef(source: .ouraAPI, recordID: "hr-\(Int(timestamp.timeIntervalSince1970))"),
                timestamp: timestamp, bpm: sample.bpm, context: context, sourceBundleID: bundleID
            )
        }
    }

    public static func activities(_ activities: [OuraDailyActivity]) -> [DailyActivity] {
        activities.compactMap { activity in
            LocalDate(isoString: activity.day).map {
                DailyActivity(ref: SourceRef(source: .ouraAPI, recordID: activity.id), day: $0,
                              activeEnergyKcal: activity.activeCalories, steps: activity.steps)
            }
        }
    }
}
