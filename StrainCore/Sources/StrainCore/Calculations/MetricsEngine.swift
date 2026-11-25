import Foundation

public struct MetricsSettings: Codable, Sendable, Hashable {
    public var profile = UserProfile()
    public var workoutPriority = SourcePriority.defaultWorkouts
    public var nightlyPriority = SourcePriority.defaultNightly
    public var referenceTRIMP = 250.0
    public var referenceStrain = 18.0
    public var trimp = TRIMPConfig()
    public var recovery = RecoveryConfig()
    public var load = TrainingLoadConfig()

    public init() {}

    public var scale: StrainScale { StrainScale(referenceTRIMP: referenceTRIMP, referenceStrain: referenceStrain) }
}

public struct WorkoutSummary: Identifiable, Hashable, Sendable {
    public var cluster: WorkoutCluster
    public var strain: WorkoutStrain
    public var id: String { cluster.id }
}

public struct DayComputation: Hashable, Sendable {
    public var strain: DayStrain
    public var workouts: [WorkoutSummary]
}

public struct Dashboard: Hashable, Sendable {
    public var day: LocalDate
    public var strain: DayStrain
    public var workouts: [WorkoutSummary]
    public var recovery: RecoveryResult
    public var night: ResolvedNight?
    public var sleepPerformance: Double?
    public var target: StrainTarget
    public var load: TrainingLoadPoint?
    public var bounds: HeartRateBounds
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

    public init(settings: MetricsSettings, timeZone: TimeZone = .current) {
        self.settings = settings
        self.timeZone = timeZone
    }

    public func resolvedNights(_ nights: [NightlyRecovery]) -> [ResolvedNight] {
        NightlyRecoveryResolver(priority: settings.nightlyPriority).resolve(nights)
    }

    public func bounds(nights: [ResolvedNight], asOf day: LocalDate) -> HeartRateBounds {
        settings.profile.heartRateBounds(baselineResting: RestingHeartRateBaseline.estimate(from: nights, asOf: day))
    }

    public func clusters(_ workouts: [Workout], overrides: [DedupOverride]) -> [WorkoutCluster] {
        WorkoutDeduplicator(config: WorkoutDedupConfig(priority: settings.workoutPriority)).deduplicate(workouts, overrides: overrides)
    }

    public func heartRateMinutes(_ samples: [HeartRateSample], clusters: [WorkoutCluster]) -> [HeartRateMinute] {
        let windows = clusters.flatMap { $0.members.map(WorkoutWindow.init) }
        return HeartRateDeduplicator(priority: settings.workoutPriority).deduplicate(samples, workoutWindows: windows)
    }

    /// `workouts` and `heartRates` should cover the day plus a margin so clusters at the day boundary are complete.
    public func compute(day: LocalDate, workouts: [Workout], heartRates: [HeartRateSample], overrides: [DedupOverride],
                        bounds: HeartRateBounds) -> DayComputation {
        let calculator = strainCalculator(bounds)
        let allClusters = clusters(workouts, overrides: overrides)
        let minutes = heartRateMinutes(heartRates, clusters: allClusters)
        let summaries = allClusters
            .filter { $0.primary.localDay(fallback: timeZone) == day }
            .map { WorkoutSummary(cluster: $0, strain: calculator.workoutStrain($0.primary, minutes: minutes)) }
        return DayComputation(strain: calculator.dayStrain(minutes, day: day, timeZone: timeZone), workouts: summaries)
    }

    public func dashboard(day: LocalDate, workouts: [Workout], heartRates: [HeartRateSample], overrides: [DedupOverride],
                          nights: [NightlyRecovery], loads: [DailyLoad]) -> Dashboard {
        let resolved = resolvedNights(nights)
        let bounds = bounds(nights: resolved, asOf: day)
        let computation = compute(day: day, workouts: workouts, heartRates: heartRates, overrides: overrides, bounds: bounds)
        let recovery = RecoveryCalculator(config: settings.recovery).recovery(for: day, nights: resolved, sleepNeedHours: settings.profile.sleepNeedHours)
        let night = resolved.first { $0.night == day }

        let history = loads.filter { $0.day != day } + [DailyLoad(day: day, trimp: computation.strain.trimp)]
        let loadPoint = TrainingLoadCalculator(config: settings.load).series(history, through: day).last { $0.day == day }

        let target = TargetStrainAdvisor(calculator: strainCalculator(bounds))
            .target(recovery: recovery.score?.zone, acwr: loadPoint?.acwrBand, currentStrain: computation.strain.strain)

        return Dashboard(
            day: day, strain: computation.strain, workouts: computation.workouts, recovery: recovery, night: night,
            sleepPerformance: night.map { min(100, 100 * $0.recovery.sleepDuration / (settings.profile.sleepNeedHours * 3600)) },
            target: target, load: loadPoint, bounds: bounds
        )
    }

    public func workoutDetail(clusterID: String, workouts: [Workout], heartRates: [HeartRateSample], overrides: [DedupOverride],
                              nights: [NightlyRecovery]) -> WorkoutDetail? {
        let allClusters = clusters(workouts, overrides: overrides)
        guard let cluster = allClusters.first(where: { $0.id == clusterID || $0.memberRefs.map(\.description).contains(clusterID) }) else { return nil }
        let bounds = bounds(nights: resolvedNights(nights), asOf: cluster.primary.localDay(fallback: timeZone))
        let minutes = heartRateMinutes(heartRates, clusters: allClusters)
        let inWorkout = minutes.filter { cluster.primary.interval.contains($0.start) }
        return WorkoutDetail(
            summary: WorkoutSummary(cluster: cluster, strain: strainCalculator(bounds).workoutStrain(cluster.primary, minutes: minutes)),
            heartRate: inWorkout, zones: HeartRateZones(maxHeartRate: bounds.max)
        )
    }

    private func strainCalculator(_ bounds: HeartRateBounds) -> StrainCalculator {
        StrainCalculator(bounds: bounds, sex: settings.profile.sex, scale: settings.scale, config: settings.trimp)
    }
}
