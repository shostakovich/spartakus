import Foundation

public enum OuraMapper {
    static let bundleID = "com.ouraring.api"

    public static func nights(sleeps: [OuraSleep], readiness: [OuraDailyReadiness], spo2: [OuraDailySpO2] = []) -> [NightlyRecovery] {
        let temperatureByDay = Dictionary(readiness.compactMap { r in r.temperatureDeviation.map { (r.day, $0) } }, uniquingKeysWith: { a, _ in a })
        let spo2ByDay = Dictionary(spo2.compactMap { s in s.spo2Percentage?.average.map { (s.day, $0) } }.filter { $0.1 > 0 },
                                   uniquingKeysWith: { a, _ in a })
        let candidates = sleeps.filter { $0.type != "deleted" }
        return Dictionary(grouping: candidates, by: \.day).compactMap { day, sleeps -> NightlyRecovery? in
            let main = sleeps.max { a, b in
                let keyA = (a.type == "long_sleep" ? 1 : 0, a.totalSleepDuration ?? 0, a.id)
                let keyB = (b.type == "long_sleep" ? 1 : 0, b.totalSleepDuration ?? 0, b.id)
                return keyA < keyB
            }!
            guard let night = LocalDate(isoString: day),
                  let start = ISODate.parse(main.bedtimeStart),
                  let end = ISODate.parse(main.bedtimeEnd) else { return nil }
            return NightlyRecovery(
                ref: SourceRef(source: .ouraAPI, recordID: main.id), night: night,
                sleepStart: start, sleepEnd: end,
                sleepDuration: main.totalSleepDuration ?? end.timeIntervalSince(start),
                timeInBed: main.timeInBed, hrv: main.averageHrv, hrvMetric: .rmssd,
                hrvSeries: (main.hrv?.items ?? []).compactMap { $0 },
                lowestHeartRate: main.lowestHeartRate, averageHeartRate: main.averageHeartRate,
                temperatureDeviation: temperatureByDay[day] ?? main.readiness?.temperatureDeviation,
                respiratoryRate: main.averageBreath.flatMap { $0 > 0 ? $0 : nil }, oxygenSaturation: spo2ByDay[day],
                sourceBundleID: bundleID
            )
        }
        .sorted { $0.night < $1.night }
    }

    public static func workouts(_ workouts: [OuraWorkout]) -> [Workout] {
        workouts.compactMap { workout in
            guard let start = ISODate.parse(workout.startDatetime), let end = ISODate.parse(workout.endDatetime) else { return nil }
            return Workout(
                ref: SourceRef(source: .ouraAPI, recordID: workout.id),
                activityName: workout.activity, start: start, end: end,
                timeZoneIdentifier: ISODate.timeZone(workout.startDatetime)?.identifier,
                energyKcal: workout.calories, distanceMeters: workout.distance, sourceBundleID: bundleID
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
