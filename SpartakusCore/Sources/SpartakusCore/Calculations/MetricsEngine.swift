import Foundation

public struct MetricsSettings: Codable, Sendable, Hashable {
    public var profile = UserProfile()
    public var workoutPriority = SourcePriority.defaultWorkouts
    public var nightlyPriority = SourcePriority.defaultNightly
    public var trimp = TRIMPConfig()
    public var recovery = RecoveryConfig()
    public var load = TrainingLoadConfig()
    public var medication = MedicationSettings()
    /// Only scales the target and the weekly load target; nothing cached depends on it.
    public var course = Course.maintain

    public init() {}

    enum CodingKeys: String, CodingKey {
        case profile, workoutPriority, nightlyPriority, trimp, recovery, load, medication, course
    }

    /// Settings saved by older versions lack newer fields; those get their defaults.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = MetricsSettings()
        profile = try container.decodeIfPresent(UserProfile.self, forKey: .profile) ?? defaults.profile
        workoutPriority = try container.decodeIfPresent(SourcePriority.self, forKey: .workoutPriority) ?? defaults.workoutPriority
        nightlyPriority = try container.decodeIfPresent(SourcePriority.self, forKey: .nightlyPriority) ?? defaults.nightlyPriority
        trimp = try container.decodeIfPresent(TRIMPConfig.self, forKey: .trimp) ?? defaults.trimp
        recovery = try container.decodeIfPresent(RecoveryConfig.self, forKey: .recovery) ?? defaults.recovery
        load = try container.decodeIfPresent(TrainingLoadConfig.self, forKey: .load) ?? defaults.load
        medication = try container.decodeIfPresent(MedicationSettings.self, forKey: .medication) ?? defaults.medication
        course = (try? container.decodeIfPresent(Course.self, forKey: .course)) ?? defaults.course
    }
}

public struct WorkoutSummary: Identifiable, Hashable, Sendable {
    public var cluster: WorkoutCluster
    public var exertion: WorkoutExertion
    public var training: Training
    public var id: String { cluster.id }
}

public struct DayComputation: Hashable, Sendable {
    public var exertion: DayExertion
    public var workouts: [WorkoutSummary]
}

public struct Dashboard: Hashable, Sendable {
    public var day: LocalDate
    /// Nil before all-day heart rate exists, like `load` and `target`.
    public var exertion: DayExertion?
    public var workouts: [WorkoutSummary]
    public var recovery: RecoveryResult
    public var night: ResolvedNight?
    public var sleepPerformance: Double?
    public var target: ExertionTarget?
    public var load: TrainingLoadPoint?
    public var bounds: HeartRateBounds
    /// The medication segment the day lies in (`.unbounded` without phases).
    public var segment: PhaseSegment = .unbounded
    public var maxHeartRate: MaxHeartRateEstimate = MaxHeartRateEstimate(value: 0, origin: .formula)
    public var jump: RestingHeartRateJump?
    /// Newest first, the selected day included.
    public var recentNights: [NightRecoverySummary] = []
    /// Need, debt, regularity, bedtime and lowest heart rate around the night that ended on `day`.
    public var sleep: SleepSummary?
    /// HRV status of the last `ReadinessConfig.hrvStatusHistoryDays` days, oldest first (days without one left out).
    public var hrvStatusHistory: [HRVStatus] = []

    public var phase: MedicationPhase? { segment.phase }
}

public struct SleepSummary: Hashable, Sendable {
    /// Need of the night that ended on the day.
    public var need: SleepNeed
    /// The night alone; nil when there was no night.
    public var sleptHours: Double?
    /// Naps that counted toward that night (in `need.napHours`, repeated here for the views).
    public var napHours: Double { need.napHours }
    /// Night plus naps.
    public var totalSleptHours: Double? { sleptHours.map { $0 + napHours } }
    public var timeInBedHours: Double?
    /// Debt after that night.
    public var debtHours: Double
    /// The last 14 nights, oldest first.
    public var debt: [SleepDebtNight]
    public var nightsToHalveDebt: Int?
    /// Need of the coming night (exertion of the day so far, debt after last night).
    public var tonight: SleepNeed
    public var bedtime: BedtimePlan?
    public var regularity: SleepRegularity?
    public var nadir: NightNadir?
    /// Rolling mean of the heart rate during the night, for the chart.
    public var heartRate: [HeartRatePoint]

    /// Asleep / in bed, 0–1.
    public var efficiency: Double? {
        guard let sleptHours, let timeInBedHours, timeInBedHours > 0 else { return nil }
        return min(1, sleptHours / timeInBedHours)
    }

    /// Slept (with naps) / need, 0–100.
    public var performance: Double? {
        totalSleptHours.map { min(100, 100 * $0 / max(0.1, need.totalHours)) }
    }
}

public struct NightRecoverySummary: Hashable, Sendable {
    public var day: LocalDate
    public var night: ResolvedNight?
    public var recovery: RecoveryResult
}

public struct WorkoutDetail: Hashable, Sendable {
    public var summary: WorkoutSummary
    public var heartRate: [HeartRateMinute]
    public var zones: HeartRateZones
}

/// Wires dedup and calculations together for one day. Pure: same input, same output.
public struct MetricsEngine: Sendable {
    public var settings: MetricsSettings
    public var timeZone: TimeZone
    public var sleepConfig: SleepConfig
    public var readinessConfig: ReadinessConfig
    public var trainingConfig: TrainingConfig

    public init(settings: MetricsSettings, timeZone: TimeZone = .current, sleepConfig: SleepConfig = .init(),
                readinessConfig: ReadinessConfig = .init(), trainingConfig: TrainingConfig = .init()) {
        self.settings = settings
        self.timeZone = timeZone
        self.sleepConfig = sleepConfig
        self.readinessConfig = readinessConfig
        self.trainingConfig = trainingConfig
    }

    static let usualRecoveryDays = 28
    static let minimumUsualRecoveryDays = 7

    /// Days of nights a dashboard needs: the baseline of the oldest day of the HRV status chart or the usual Tagesform.
    public var nightHistoryDays: Int {
        settings.recovery.baselineDays + max(readinessConfig.hrvStatusHistoryDays, Self.usualRecoveryDays) + 1
    }

    /// The median Tagesform of the days before `day`, once enough of them have a score.
    func usualRecovery(before day: LocalDate, inputs: RecoveryInputs, calculator: RecoveryCalculator) -> Double? {
        let scores = (1...Self.usualRecoveryDays).compactMap {
            calculator.recovery(for: day.adding(days: -$0), inputs: inputs, medication: settings.medication).score?.value
        }
        return scores.count >= Self.minimumUsualRecoveryDays ? median(scores) : nil
    }

    /// Exertion per day from cached loads.
    public func exertions(_ loads: [DailyLoad]) -> [LocalDate: Double] {
        let scale = ExertionScale()
        return Dictionary(loads.map { ($0.day, scale.exertion(fromTRIMP: $0.trimp)) }, uniquingKeysWith: { _, last in last })
    }

    public func sleepNeeds(nights: [ResolvedNight], exertions: [LocalDate: Double], naps: [LocalDate: Double] = [:]) -> SleepNeedCalculator {
        SleepNeedCalculator(config: sleepConfig, baseHours: settings.profile.sleepNeedHours, nights: nights, exertions: exertions, naps: naps)
    }

    /// Main sleeps only; naps go through `naps(_:nights:)`.
    public func resolvedNights(_ nights: [NightlyRecovery]) -> [ResolvedNight] {
        NightlyRecoveryResolver(priority: settings.nightlyPriority).resolve(nights)
    }

    /// Nap hours per night they count toward.
    public func naps(_ records: [NightlyRecovery], nights: [ResolvedNight]) -> [LocalDate: Double] {
        NightlyRecoveryResolver(priority: settings.nightlyPriority).naps(records, nights: nights, timeZone: timeZone)
    }

    public var schedule: MedicationSchedule { settings.medication.schedule }

    private var boundsResolver: PhaseBoundsResolver {
        PhaseBoundsResolver(profile: settings.profile, medication: settings.medication)
    }

    /// Max HR and resting HR of the medication phase `day` lies in. Without phases: the profile's max HR
    /// and the 30-night resting HR median, as always.
    public func bounds(nights: [ResolvedNight], asOf day: LocalDate, workoutPeaks: [WorkoutPeak] = []) -> HeartRateBounds {
        boundsResolver.bounds(nights: nights, asOf: day, workoutPeaks: workoutPeaks)
    }

    public func heartRateProfile(nights: [ResolvedNight], asOf day: LocalDate, workoutPeaks: [WorkoutPeak]) -> HeartRateProfile {
        boundsResolver.profile(nights: nights, asOf: day, workoutPeaks: workoutPeaks)
    }

    public func maxHeartRate(asOf day: LocalDate, workoutPeaks: [WorkoutPeak]) -> MaxHeartRateEstimate {
        boundsResolver.maxHeartRate(in: schedule.segment(on: day), asOf: day, workoutPeaks: workoutPeaks)
    }

    /// The max HR each phase calculates with on its last day (today for a running one), for the phase list.
    public func maxHeartRates(workoutPeaks: [WorkoutPeak], today: LocalDate) -> [UUID: MaxHeartRateEstimate] {
        Dictionary(schedule.segments.compactMap { segment in
            segment.phase.map { ($0.id, boundsResolver.maxHeartRate(in: segment, asOf: min(segment.end ?? today, today), workoutPeaks: workoutPeaks)) }
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Days computed with a max heart rate that `peaks` no longer give: a late or changed peak moves the estimate
    /// of the days whose window holds it, and of earlier days that bridged with the segment's first estimate.
    /// `used` is the max heart rate each stored day was computed with.
    public func staleMaxHeartRateDays(used: [LocalDate: Double], peaks: [WorkoutPeak]) -> Set<LocalDate> {
        Set(used.compactMap { day, value in maxHeartRate(asOf: day, workoutPeaks: peaks).value == value ? nil : day })
    }

    var peakFinder: WorkoutPeakFinder {
        WorkoutPeakFinder(config: settings.medication.config.maxHeartRate)
    }

    var recoveryCalculator: RecoveryCalculator {
        RecoveryCalculator(config: settings.recovery, readiness: readinessConfig)
    }

    /// Everything recovery reads, built once. `exertions` feed the sleep need and the previous-day contributor,
    /// `loads` the ACWR (DECISIONS.md, 1 and 4).
    public func recoveryInputs(nights: [ResolvedNight], exertions: [LocalDate: Double], loads: [DailyLoad],
                               naps: [LocalDate: Double] = [:]) -> RecoveryInputs {
        let regularity = SleepRegularityCalculator(config: sleepConfig, timeZone: timeZone)
        return RecoveryInputs(
            nights: nights, needs: sleepNeeds(nights: nights, exertions: exertions, naps: naps), exertions: exertions,
            load: TrainingLoadCalculator(config: settings.load).series(loads),
            sleepTimes: Dictionary(nights.map { ($0.night, regularity.times($0)) }, uniquingKeysWith: { first, _ in first })
        )
    }

    /// `exertions` default to those of `loads`.
    public func recovery(for day: LocalDate, nights: [ResolvedNight], exertions: [LocalDate: Double]? = nil,
                         loads: [DailyLoad] = [], naps: [LocalDate: Double] = [:]) -> RecoveryResult {
        let inputs = recoveryInputs(nights: nights, exertions: exertions ?? self.exertions(loads), loads: loads, naps: naps)
        return recoveryCalculator.recovery(for: day, inputs: inputs, medication: settings.medication)
    }

    /// Recovery of every night, each against its own baseline. Linear in the number of nights: the inputs are
    /// built once and every night only looks up its windows.
    public func recoveryHistory(nights: [ResolvedNight], loads: [DailyLoad], naps: [LocalDate: Double] = [:]) -> [LocalDate: RecoveryResult] {
        let inputs = recoveryInputs(nights: nights, exertions: exertions(loads), loads: loads, naps: naps)
        let calculator = recoveryCalculator
        return Dictionary(nights.map { ($0.night, calculator.recovery(for: $0.night, inputs: inputs, medication: settings.medication)) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// Lowest rolling heart rate inside the night's sleep window. `heartRates` should cover the night.
    public func nightNadir(_ night: ResolvedNight, heartRates: [HeartRateSample]) -> NightNadir? {
        NightNadirFinder(config: sleepConfig).nadir(heartRateMinutes(heartRates, clusters: []),
                                                    sleepStart: night.recovery.sleepStart, sleepEnd: night.recovery.sleepEnd)
    }

    public func sleepSummary(day: LocalDate, nights: [ResolvedNight], exertions: [LocalDate: Double],
                             nightHeartRates: [HeartRateSample], naps: [LocalDate: Double] = [:]) -> SleepSummary {
        let needs = sleepNeeds(nights: nights, exertions: exertions, naps: naps)
        let night = nights.first { $0.night == day }
        let tonight = needs.need(for: day.adding(days: 1))
        let minutes = heartRateMinutes(nightHeartRates, clusters: [])
        let finder = NightNadirFinder(config: sleepConfig)
        return SleepSummary(
            need: needs.need(for: day),
            sleptHours: night.map { $0.recovery.sleepDuration / 3600 },
            timeInBedHours: night?.recovery.timeInBed.map { $0 / 3600 },
            debtHours: needs.debt(after: day),
            debt: needs.debtSeries(through: day),
            nightsToHalveDebt: needs.nightsToHalveDebt(after: day),
            tonight: tonight,
            bedtime: BedtimeAdvisor(config: sleepConfig, timeZone: timeZone).plan(for: tonight.night, need: tonight, nights: nights),
            regularity: SleepRegularityCalculator(config: sleepConfig, timeZone: timeZone).regularity(of: day, nights: nights),
            nadir: night.flatMap { finder.nadir(minutes, sleepStart: $0.recovery.sleepStart, sleepEnd: $0.recovery.sleepEnd) },
            heartRate: night.map { finder.curve(minutes, sleepStart: $0.recovery.sleepStart, sleepEnd: $0.recovery.sleepEnd) } ?? []
        )
    }

    public func restingHeartRateJump(nights: [ResolvedNight], asOf day: LocalDate) -> RestingHeartRateJump? {
        guard settings.medication.detectRestingHeartRateJumps else { return nil }
        return RestingHeartRateJumpDetector(config: settings.medication.config)
            .detect(nights: nights, asOf: day, segment: schedule.segment(on: day))
    }

    /// The held peak of each training of a computed day, the input of the max HR estimate.
    public func workoutPeaks(_ computation: DayComputation) -> [WorkoutPeak] {
        computation.workouts.compactMap { summary in
            summary.exertion.peak.map { WorkoutPeak(day: computation.exertion.day, bpm: $0) }
        }
    }

    public func clusters(_ workouts: [Workout], overrides: [DedupOverride]) -> [WorkoutCluster] {
        WorkoutDeduplicator(config: WorkoutDedupConfig(priority: settings.workoutPriority)).deduplicate(workouts, overrides: overrides)
    }

    public func heartRateMinutes(_ samples: [HeartRateSample], clusters: [WorkoutCluster]) -> [HeartRateMinute] {
        let windows = clusters.flatMap { $0.members.map(WorkoutWindow.init) }
        return HeartRateDeduplicator(priority: settings.workoutPriority).deduplicate(samples, workoutWindows: windows)
    }

    /// What exertion and zones are computed from: every sample of the source chosen per minute (DECISIONS.md, 8).
    /// The night's lowest heart rate and its curve use minute means (`heartRateMinutes`).
    public func heartRatePoints(_ samples: [HeartRateSample], clusters: [WorkoutCluster]) -> [HeartRateMinute] {
        let windows = clusters.flatMap { $0.members.map(WorkoutWindow.init) }
        return HeartRateDeduplicator(priority: settings.workoutPriority).readings(samples, workoutWindows: windows)
    }

    /// `workouts` and `heartRates` should cover the day plus a margin so clusters at the day boundary are complete.
    public func compute(day: LocalDate, workouts: [Workout], heartRates: [HeartRateSample], overrides: [DedupOverride],
                        bounds: HeartRateBounds) -> DayComputation {
        compute(day: day, workouts: workouts, heartRates: heartRates, overrides: overrides, bounds: { _ in bounds })
    }

    /// Peaks don't depend on the bounds, so they come first: `bounds` gets the day's own peaks, which count for
    /// its max heart rate.
    public func compute(day: LocalDate, workouts: [Workout], heartRates: [HeartRateSample], overrides: [DedupOverride],
                        bounds: ([WorkoutPeak]) -> HeartRateBounds) -> DayComputation {
        let allClusters = clusters(workouts, overrides: overrides)
        let dayClusters = allClusters.filter { $0.localDay(fallback: timeZone) == day }
        let finder = peakFinder
        let peaks = dayClusters.map { finder.peak(heartRates, in: $0.interval) }
        let calculator = exertionCalculator(bounds(peaks.compactMap { $0.map { WorkoutPeak(day: day, bpm: $0) } }))
        let minutes = heartRatePoints(heartRates, clusters: allClusters)
        let summaries = zip(dayClusters, peaks).map { cluster, peak in
            var exertion = calculator.workoutExertion(over: cluster.interval, minutes: minutes)
            exertion.peak = peak
            return summary(cluster, exertion: exertion)
        }
        return DayComputation(exertion: calculator.dayExertion(minutes, day: day, timeZone: timeZone), workouts: summaries)
    }

    /// `nightHeartRates` cover the night that ended on `day` (for its lowest heart rate).
    public func dashboard(day: LocalDate, workouts: [Workout], heartRates: [HeartRateSample], overrides: [DedupOverride],
                          nights: [NightlyRecovery], loads: [DailyLoad], workoutPeaks: [WorkoutPeak] = [],
                          nightHeartRates: [HeartRateSample] = [], hasDayValues: Bool = true) -> Dashboard {
        let resolved = resolvedNights(nights)
        let naps = naps(nights, nights: resolved)
        // The day's own peaks count for its max heart rate; the stored ones of the day may be from before them.
        let otherPeaks = workoutPeaks.filter { $0.day != day }
        var peaks = otherPeaks
        var bounds = HeartRateBounds(max: 0, resting: 0)
        let computation = compute(day: day, workouts: workouts, heartRates: heartRates, overrides: overrides) { dayPeaks in
            peaks = otherPeaks + dayPeaks
            bounds = self.bounds(nights: resolved, asOf: day, workoutPeaks: peaks)
            return bounds
        }
        let dayExertion = hasDayValues ? computation.exertion : nil
        var exertions = exertions(loads.filter { $0.day != day })
        exertions[day] = dayExertion?.exertion
        let needs = sleepNeeds(nights: resolved, exertions: exertions, naps: naps)
        let history = loads.filter { $0.day != day } + [dayExertion.map { DailyLoad(day: day, trimp: $0.trimp) }].compactMap { $0 }
        let inputs = recoveryInputs(nights: resolved, exertions: exertions, loads: history, naps: naps)
        let calculator = recoveryCalculator
        let recovery = calculator.recovery(for: day, inputs: inputs, medication: settings.medication)
        let segment = schedule.segment(on: day)
        let night = resolved.first { $0.night == day }

        let loadConfig = settings.load
        let series = hasDayValues ? TrainingLoadCalculator(config: loadConfig).series(history, through: day) : []
        let loadPoint = series.last { $0.day == day }
        // Yesterday's load, so the target holds still while the day's trainings come in.
        let yesterday = series.last { $0.day < day }
        let fitness = series.count >= loadConfig.minimumHistoryDaysForACWR ? yesterday?.ctl : nil

        let target = dayExertion.map {
            TargetExertionAdvisor(calculator: exertionCalculator(bounds)).target(
                recovery: recovery.score?.value,
                usualRecovery: fitness == nil ? nil : usualRecovery(before: day, inputs: inputs, calculator: calculator),
                fitness: fitness, acwr: yesterday?.acwrBand, course: settings.course, currentExertion: $0.exertion)
        }

        return Dashboard(
            day: day, exertion: dayExertion, workouts: computation.workouts, recovery: recovery, night: night,
            sleepPerformance: needs.sleptHours(for: day).map { min(100, 100 * $0 / needs.need(for: day).totalHours) },
            target: target, load: loadPoint, bounds: bounds, segment: segment,
            maxHeartRate: boundsResolver.maxHeartRate(in: segment, asOf: day, workoutPeaks: peaks),
            jump: restingHeartRateJump(nights: resolved, asOf: day),
            recentNights: (0..<7).map { offset in
                let past = day.adding(days: -offset)
                return NightRecoverySummary(day: past, night: resolved.first { $0.night == past },
                                            recovery: offset == 0 ? recovery : calculator.recovery(for: past, inputs: inputs, medication: settings.medication))
            },
            sleep: sleepSummary(day: day, nights: resolved, exertions: exertions, nightHeartRates: nightHeartRates, naps: naps),
            hrvStatusHistory: (0..<readinessConfig.hrvStatusHistoryDays).reversed().compactMap {
                calculator.hrvStatus(for: day.adding(days: -$0), inputs: inputs, medication: settings.medication)
            }
        )
    }

    public func workoutDetail(clusterID: String, workouts: [Workout], heartRates: [HeartRateSample], overrides: [DedupOverride],
                              nights: [NightlyRecovery], workoutPeaks: [WorkoutPeak] = []) -> WorkoutDetail? {
        let allClusters = clusters(workouts, overrides: overrides)
        guard let cluster = allClusters.first(where: { $0.id == clusterID || $0.memberRefs.map(\.description).contains(clusterID) }) else { return nil }
        let bounds = bounds(nights: resolvedNights(nights), asOf: cluster.localDay(fallback: timeZone), workoutPeaks: workoutPeaks)
        let minutes = heartRatePoints(heartRates, clusters: allClusters)
        let inWorkout = minutes.filter { cluster.interval.contains($0.start) }
        var exertion = exertionCalculator(bounds).workoutExertion(over: cluster.interval, minutes: minutes)
        exertion.peak = peakFinder.peak(heartRates, in: cluster.interval)
        return WorkoutDetail(summary: summary(cluster, exertion: exertion), heartRate: inWorkout, zones: HeartRateZones(maxHeartRate: bounds.max))
    }

    private func summary(_ cluster: WorkoutCluster, exertion: WorkoutExertion) -> WorkoutSummary {
        WorkoutSummary(cluster: cluster, exertion: exertion,
                       training: TrainingBuilder(config: trainingConfig).training(cluster, exertion: exertion, timeZone: timeZone))
    }

    private func exertionCalculator(_ bounds: HeartRateBounds) -> ExertionCalculator {
        ExertionCalculator(bounds: bounds, sex: settings.profile.sex, config: settings.trimp)
    }
}
