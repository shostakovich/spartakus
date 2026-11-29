import Foundation

/// Invented data that fills every screen: fourteen months of nights, three months of heart rate and workouts,
/// a journal whose tags really move the nights, and a running beta-blocker phase. The same `now` gives the same data.
public struct DemoData: Sendable {
    public let now: Date
    public let timeZone: TimeZone
    public let settings: MetricsSettings
    public let journal: Journal
    public let batch: ImportBatch

    /// `betaBlockerDays`: how long ago the beta blocker started. A few days give the resting heart rate jump that
    /// asks the user to enter the phase.
    public init(now: Date = .now, timeZone: TimeZone = .current, betaBlockerDays: Int = 150) {
        self.now = now
        self.timeZone = timeZone
        let plan = DemoPlan(now: now, timeZone: timeZone, phaseDays: betaBlockerDays)
        settings = plan.settings
        journal = plan.journal
        batch = plan.batch
    }
}

/// Hands the demo data to the regular sync once.
public struct DemoImporter: SourceImporter {
    public let id = "demo"
    private let data: DemoData

    public init(data: DemoData) {
        self.data = data
    }

    public func importChanges(since anchor: SyncAnchor?) async throws -> ImportResult {
        if let anchor, anchor.tokens[id] != nil { return ImportResult(batch: ImportBatch(), anchor: anchor) }
        return ImportResult(batch: data.batch, anchor: SyncAnchor(tokens: [id: Data()], lastSync: data.now))
    }
}

// MARK: The invented person

private enum Salt: UInt64 {
    case alcohol = 1, lateMeal, magnesium, stress, journalGap, skippedWorkout
    case hrv, restingHeartRate, bedtime, wake, awake, temperature, breathing, oxygen
    case energy, steps, walkingHeartRate, heartRateRecovery, vo2Max, mindful
    case nightSample = 1_000, daySample = 2_000, workoutSample = 3_000
}

/// What the person did on a day; it shows in the night after.
private struct Habits {
    var alcohol: Bool
    /// A long evening five days ago, so the last week has one poor night whatever the weekday.
    var party: Bool
    var lateMeal: Bool
    var magnesium: Bool
    var stress: Bool
    var sauna: Bool

    var tags: Set<String> {
        var tags = Set<String>()
        if alcohol { tags.insert("alkohol") }
        if lateMeal { tags.insert("spaetes-essen") }
        if magnesium { tags.insert("magnesium") }
        if stress { tags.insert("stress") }
        if sauna { tags.insert("sauna") }
        return tags
    }
}

private struct PlannedWorkout {
    var name: String
    var startHour: Double
    var minutes: Double
    /// Share of the heart-rate reserve while working.
    var effort: Double
    var intervals = false
    var kilometresPerHour: Double?
    /// Oura noticed it too.
    var secondSource = false
}

private struct DemoPlan {
    let now: Date
    let today: LocalDate
    let timeZone: TimeZone

    init(now: Date, timeZone: TimeZone, phaseDays: Int) {
        self.now = now
        self.timeZone = timeZone
        self.phaseDays = phaseDays
        today = LocalDate(now, in: timeZone)
    }

    private let nightDays = 420
    private let heartRateDays = 90
    private let journalDays = 70
    private let phaseDays: Int
    private let restingUnderBetaBlocker = 46.0
    private let restingWithout = 54.0
    private let heartRateReserve = 106.0

    private var phaseStart: LocalDate { today.adding(days: -phaseDays) }

    var settings: MetricsSettings {
        var settings = MetricsSettings()
        settings.medication.phases = [MedicationPhase(
            id: UUID(uuidString: "00000000-0000-4000-8000-0000000DE300")!, kind: .betaBlocker, start: phaseStart,
            maxHeartRateSource: .workouts, note: "Bisoprolol 2,5 mg"
        )]
        return settings
    }

    /// Saved days up to the day before yesterday; yesterday is left open so Heute asks for it.
    var journal: Journal {
        let days = (2...journalDays).map { today.adding(days: -$0) }.filter { unit($0, .journalGap) > 0.1 }
        return Journal(entries: days.map { day in
            JournalEntry(day: day, tags: habits(on: day).tags, confirmed: true, modifiedAt: at(day.adding(days: 1), hour: 8))
        })
    }

    var batch: ImportBatch {
        let allDays = (0..<nightDays).map { today.adding(days: -$0) }
        let recentDays = Array(allDays.prefix(heartRateDays))
        let workouts = recentDays.flatMap { day in workouts(on: day).map { (day, $0) } }
        return ImportBatch(
            workouts: workouts.flatMap { records(of: $0.1, on: $0.0) },
            heartRates: (recentDays.flatMap(heartRates(on:)) + workouts.flatMap { heartRates(of: $0.1, on: $0.0) }).filter { $0.timestamp <= now },
            nights: (allDays.map(night(endingOn:)) + [nap]).filter { $0.sleepEnd <= now },
            activities: recentDays.map(activity(on:)),
            vitals: (allDays.flatMap(dailyVitals(on:)) + workouts.compactMap { heartRateRecovery(after: $0.1, on: $0.0) }).filter { $0.date <= now },
            mindful: recentDays.compactMap(mindful(on:)).filter { $0.end <= now },
            tracks: workouts.compactMap { track(of: $0.1, on: $0.0) }.filter { ($0.points.last?.time ?? now) <= now }
        )
    }

    /// An invented loop for trainings that cover a distance: an oval whose length is the distance, a point every five
    /// seconds, gently rolling. The place is invented too; nothing in the demo comes from a real person.
    private static let loopCentre = Coordinate(latitude: 47.402, longitude: 10.278)

    private func track(of workout: PlannedWorkout, on day: LocalDate) -> WorkoutTrack? {
        guard let speed = workout.kilometresPerHour else { return nil }
        let start = start(of: workout, on: day)
        let length = speed * workout.minutes / 60 * 1000
        let radius = length / (2 * .pi)
        let steps = Int(workout.minutes * 12)
        let metresPerDegree = 111_320.0
        let points = (0...steps).map { step in
            let angle = 2 * Double.pi * Double(step) / Double(steps)
            return WorkoutTrack.Point(
                time: start.addingTimeInterval(Double(step) * 5),
                latitude: Self.loopCentre.latitude + radius * 0.6 * sin(angle) / metresPerDegree,
                longitude: Self.loopCentre.longitude + radius * (cos(angle) - 1) / (metresPerDegree * cos(Self.loopCentre.latitude * .pi / 180)),
                altitude: 820 + 18 * sin(2 * angle)
            )
        }
        return WorkoutTrack(workout: SourceRef(source: .appleWatch, recordID: "demo-workout-\(day)"), points: points)
    }

    // MARK: Habits and training

    /// Monday is 0.
    private func weekday(_ day: LocalDate) -> Int { ((day.dayNumber + 3) % 7 + 7) % 7 }

    private func habits(on day: LocalDate) -> Habits {
        let weekendEvening = [4, 5].contains(weekday(day))
        let daysAgo = day.days(until: today)
        return Habits(
            alcohol: unit(day, .alcohol) < (weekendEvening ? 0.6 : 0.07) || daysAgo == 5,
            party: daysAgo == 5,
            lateMeal: unit(day, .lateMeal) < 0.2,
            magnesium: unit(day, .magnesium) < 0.45,
            stress: unit(day, .stress) < 0.15,
            sauna: [9, 23, 37].contains(daysAgo)
        )
    }

    /// Today only counts what is already done, and always has a run after getting up so Heute shows a workout.
    private func workouts(on day: LocalDate) -> [PlannedWorkout] {
        let planned = unit(day, .skippedWorkout) < 0.15 ? [] : weeklyPlan(weekday(day))
        guard day == today else { return planned }
        let done = planned.filter { end(of: $0, on: day) <= now }
        return done.isEmpty ? [morningRun].filter { end(of: $0, on: day) <= now } : done
    }

    private var morningRun: PlannedWorkout {
        let wakeHour = sleepEnd(endingOn: today).timeIntervalSince(today.startDate(in: timeZone)) / 3600
        return PlannedWorkout(name: "Running", startHour: wakeHour + 0.4, minutes: 35, effort: 0.6, kilometresPerHour: 9.5)
    }

    private func weeklyPlan(_ weekday: Int) -> [PlannedWorkout] {
        switch weekday {
        case 0: [PlannedWorkout(name: "Running", startHour: 18, minutes: 45, effort: 0.68, kilometresPerHour: 10.5)]
        case 2: [PlannedWorkout(name: "Traditional Strength Training", startHour: 20.25, minutes: 50, effort: 0.45)]
        case 3: [PlannedWorkout(name: "Running", startHour: 7.5, minutes: 40, effort: 0.62, intervals: true, kilometresPerHour: 11.5)]
        case 5: [PlannedWorkout(name: "Cycling", startHour: 9.75, minutes: 120, effort: 0.55, kilometresPerHour: 26, secondSource: true)]
        case 6: [PlannedWorkout(name: "Yoga", startHour: 9.5, minutes: 30, effort: 0.25)]
        default: []
        }
    }

    private func start(of workout: PlannedWorkout, on day: LocalDate) -> Date { at(day, hour: workout.startHour) }

    private func end(of workout: PlannedWorkout, on day: LocalDate) -> Date {
        start(of: workout, on: day).addingTimeInterval(workout.minutes * 60)
    }

    private func records(of workout: PlannedWorkout, on day: LocalDate) -> [Workout] {
        let start = start(of: workout, on: day), end = end(of: workout, on: day)
        let route = track(of: workout, on: day)
        let watch = Workout(
            ref: SourceRef(source: .appleWatch, recordID: "demo-workout-\(day)"), activityName: workout.name, start: start, end: end,
            timeZoneIdentifier: timeZone.identifier, energyKcal: (workout.minutes * (3 + 10 * workout.effort)).rounded(),
            distanceMeters: workout.kilometresPerHour.map { ($0 * workout.minutes / 60 * 1000).rounded() },
            hasRoute: route != nil ? true : nil, startLatitude: route?.start?.latitude, startLongitude: route?.start?.longitude
        )
        guard workout.secondSource else { return [watch] }
        return [watch, Workout(ref: SourceRef(source: .ouraAPI, recordID: "demo-workout-\(day)"), activityName: workout.name,
                               start: start.addingTimeInterval(120), end: end.addingTimeInterval(-180), timeZoneIdentifier: timeZone.identifier)]
    }

    /// How hard the day was, 0 (rest) to about 1.
    private func load(on day: LocalDate) -> Double {
        workouts(on: day).map { $0.minutes / 60 * $0.effort }.reduce(0, +)
    }

    // MARK: Nights

    private func isUnderBetaBlocker(_ day: LocalDate) -> Bool { day >= phaseStart }

    private func resting(on day: LocalDate) -> Double { isUnderBetaBlocker(day) ? restingUnderBetaBlocker : restingWithout }

    private func lowestHeartRate(endingOn day: LocalDate) -> Double {
        let evening = habits(on: day.adding(days: -1))
        return (resting(on: day) + spread(day, .restingHeartRate, 1.5) + (evening.alcohol ? 5 : 0) + (evening.party ? 5 : 0) + (evening.stress ? 2 : 0)
            + 1.5 * load(on: day.adding(days: -1))).rounded()
    }

    private func sleepStart(endingOn day: LocalDate) -> Date {
        let evening = day.adding(days: -1)
        let usual = [4, 5].contains(weekday(evening)) ? 23.5 : 22.75
        let shortNight = day.days(until: today) == 3 ? 85.0 : 0
        let habits = habits(on: evening)
        let minutes = spread(day, .bedtime, 15) + (habits.alcohol ? 35 : 0) + (habits.party ? 70 : 0) + shortNight
        return at(evening, hour: usual + minutes / 60)
    }

    private func sleepEnd(endingOn day: LocalDate) -> Date {
        at(day, hour: ([5, 6].contains(weekday(day)) ? 8.4 : 6.9) + spread(day, .wake, 10) / 60)
    }

    private func night(endingOn day: LocalDate) -> NightlyRecovery {
        let evening = habits(on: day.adding(days: -1))
        let start = sleepStart(endingOn: day), end = sleepEnd(endingOn: day)
        let awake = (18 + spread(day, .awake, 8) + (evening.alcohol ? 20 : 0)) * 60
        let lowest = lowestHeartRate(endingOn: day)
        let hrv = (isUnderBetaBlocker(day) ? 58.0 : 54) + 3 * sin(Double(day.dayNumber) / 40) + spread(day, .hrv, 4)
            - (evening.alcohol ? 15 : 0) - (evening.party ? 12 : 0) - (evening.stress ? 5 : 0) - (evening.lateMeal ? 2 : 0) - 4 * load(on: day.adding(days: -1))
        return NightlyRecovery(
            ref: SourceRef(source: .ouraAPI, recordID: "demo-night-\(day)"), night: day, sleepStart: start, sleepEnd: end,
            sleepDuration: end.timeIntervalSince(start) - awake, timeInBed: end.timeIntervalSince(start) + 12 * 60,
            hrv: hrv.rounded(), lowestHeartRate: lowest, averageHeartRate: lowest + 6,
            temperatureDeviation: (spread(day, .temperature, 0.15) + (evening.alcohol ? 0.25 : 0)).rounded(to: 2),
            respiratoryRate: (14.6 + spread(day, .breathing, 0.3) + (evening.alcohol ? 0.6 : 0)).rounded(to: 1),
            oxygenSaturation: (96.8 + spread(day, .oxygen, 0.5)).rounded(to: 1)
        )
    }

    private var nap: NightlyRecovery {
        let day = today.adding(days: -2)
        return NightlyRecovery(ref: SourceRef(source: .ouraAPI, recordID: "demo-nap-\(day)"), night: day,
                               sleepStart: at(day, hour: 13.3), sleepEnd: at(day, hour: 13.85), sleepDuration: 30 * 60, kind: .nap)
    }

    // MARK: Heart rate

    private func bpm(_ day: LocalDate, effort: Double) -> Double {
        resting(on: day) + effort * heartRateReserve
    }

    private func heartRates(on day: LocalDate) -> [HeartRateSample] {
        nightHeartRates(endingOn: day) + awakeHeartRates(on: day)
    }

    /// A valley with its lowest point early in the night, late after alcohol or a late meal.
    private func nightHeartRates(endingOn day: LocalDate) -> [HeartRateSample] {
        let evening = habits(on: day.adding(days: -1))
        let start = sleepStart(endingOn: day), length = sleepEnd(endingOn: day).timeIntervalSince(start)
        let lowestAt = evening.alcohol || evening.lateMeal ? 0.7 : 0.35
        let lowest = lowestHeartRate(endingOn: day)
        return stride(from: 0.0, to: length, by: 300).enumerated().map { index, offset in
            let distance = abs(offset / length - lowestAt)
            let bpm = lowest + 14 * distance + (distance < 0.03 ? 0 : spread(day, .nightSample, 0.8, index))
            return sample(.ouraAPI, "demo-night-hr-\(day)-\(index)", start.addingTimeInterval(offset), bpm, .rest)
        }
    }

    /// Sitting most of the day, a brisk walk three times, nothing while the watch records a workout.
    private func awakeHeartRates(on day: LocalDate) -> [HeartRateSample] {
        let wake = sleepEnd(endingOn: day), bed = sleepStart(endingOn: day.adding(days: 1))
        let busy = workouts(on: day).map { DateInterval(start: start(of: $0, on: day), end: end(of: $0, on: day)) }
        let walks = [0.18, 0.5, 0.78].map { wake.addingTimeInterval(bed.timeIntervalSince(wake) * $0) }
        return stride(from: 0.0, to: bed.timeIntervalSince(wake), by: 600).enumerated().compactMap { index, offset in
            let time = wake.addingTimeInterval(offset)
            guard !busy.contains(where: { $0.contains(time) }) else { return nil }
            let walking = walks.contains { abs($0.timeIntervalSince(time)) < 600 }
            let effort = (walking ? 0.36 : 0.09) + spread(day, .daySample, 0.03, index)
            return sample(.ouraAPI, "demo-day-hr-\(day)-\(index)", time, bpm(day, effort: effort), .allDay)
        }
    }

    /// The watch records a training every five seconds, as an Apple Watch does: the effort moves from one minute's
    /// to the next within the minute.
    private func heartRates(of workout: PlannedWorkout, on day: LocalDate) -> [HeartRateSample] {
        let start = start(of: workout, on: day)
        let perMinute = 12
        return (0..<Int(workout.minutes) * perMinute).map { index in
            let minute = index / perMinute, fraction = Double(index % perMinute) / Double(perMinute)
            let next = min(minute + 1, Int(workout.minutes) - 1)
            let planned = effort(of: workout, minute: minute) * (1 - fraction) + effort(of: workout, minute: next) * fraction
            let effort = planned + spread(day, .workoutSample, 0.02, index)
            return sample(.appleWatch, "demo-workout-hr-\(day)-\(index)", start.addingTimeInterval(Double(index) * 5), bpm(day, effort: effort), .workout)
        }
    }

    /// Five minutes of warm-up, then steady or three-minute intervals, four minutes of cool-down.
    private func effort(of workout: PlannedWorkout, minute: Int) -> Double {
        let warmUp = min(1, Double(minute + 1) / 5), coolDown = min(1, (workout.minutes - Double(minute)) / 4)
        let working = workout.intervals ? (minute / 3 % 2 == 0 ? workout.effort - 0.1 : workout.effort + 0.3) : workout.effort
        return 0.3 + (working - 0.3) * min(warmUp, coolDown)
    }

    private func sample(_ source: DataSource, _ id: String, _ time: Date, _ bpm: Double, _ context: HeartRateContext) -> HeartRateSample {
        HeartRateSample(seriesSource: source, bundleID: nil, timestamp: time, bpm: bpm.rounded(), context: context)
    }

    // MARK: Activity, vitals, mindfulness

    private func activity(on day: LocalDate) -> DailyActivity {
        let training = workouts(on: day).map { $0.minutes * (3 + 10 * $0.effort) }.reduce(0, +)
        return DailyActivity(ref: SourceRef(source: .otherHealthKit, recordID: "demo-activity-\(day)"), day: day,
                             activeEnergyKcal: (380 + spread(day, .energy, 90) + training).rounded(),
                             steps: Int(7500 + spread(day, .steps, 2500)))
    }

    private func dailyVitals(on day: LocalDate) -> [VitalSample] {
        let walking = (isUnderBetaBlocker(day) ? 92.0 : 101) + spread(day, .walkingHeartRate, 3)
        var vitals = [vital(.walkingHeartRate, "demo-walking-\(day)", at(day, hour: 15), day, walking.rounded())]
        if weekday(day) == 0 {
            vitals.append(vital(.vo2Max, "demo-vo2max-\(day)", at(day, hour: 19), day, (44.5 + spread(day, .vo2Max, 0.6)).rounded(to: 1)))
        }
        return vitals
    }

    private func heartRateRecovery(after workout: PlannedWorkout, on day: LocalDate) -> VitalSample? {
        guard workout.effort >= 0.5 else { return nil }
        return vital(.heartRateRecovery, "demo-recovery-\(day)", end(of: workout, on: day).addingTimeInterval(60), day,
                     (28 + spread(day, .heartRateRecovery, 4)).rounded())
    }

    private func vital(_ kind: VitalKind, _ id: String, _ date: Date, _ day: LocalDate, _ value: Double) -> VitalSample {
        VitalSample(ref: SourceRef(source: .appleWatch, recordID: id), kind: kind, date: date, day: day, value: value)
    }

    private func mindful(on day: LocalDate) -> MindfulSession? {
        guard [1, 4].contains(weekday(day)) || unit(day, .mindful) < 0.1 else { return nil }
        return MindfulSession(ref: SourceRef(source: .otherHealthKit, recordID: "demo-mindful-\(day)"),
                              start: at(day, hour: 7.5), end: at(day, hour: 7.5 + 10.0 / 60), day: day)
    }

    // MARK: Time and noise

    private func at(_ day: LocalDate, hour: Double) -> Date {
        day.startDate(in: timeZone).addingTimeInterval((hour * 3600).rounded())
    }

    /// 0..<1, fixed for a calendar day, a purpose and an index within the day (SplitMix64).
    private func unit(_ day: LocalDate, _ salt: Salt, _ index: Int = 0) -> Double {
        var x = UInt64(bitPattern: Int64(day.dayNumber)) &* 0x9E37_79B9_7F4A_7C15 &+ (salt.rawValue &+ UInt64(index) &* 7919) &* 0xD1B5_4A32_D192_ED03
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((x ^ (x >> 31)) >> 11) / Double(1 << 53)
    }

    /// Evenly spread in ±`width`.
    private func spread(_ day: LocalDate, _ salt: Salt, _ width: Double, _ index: Int = 0) -> Double {
        (unit(day, salt, index) * 2 - 1) * width
    }
}

private extension Double {
    func rounded(to digits: Int) -> Double {
        let factor = pow(10, Double(digits))
        return (self * factor).rounded() / factor
    }
}
