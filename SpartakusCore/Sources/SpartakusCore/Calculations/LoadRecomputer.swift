import Foundation

/// What `LoadRecomputer` reads and writes. A store implements it on top of one write transaction.
public protocol DerivedStoreAccess {
    /// The day of the first heart rate that is not workout heart rate.
    func allDayHeartRateDay() throws -> LocalDate?
    /// Days with a recording (a cluster may belong to the day before or after its start) or a cached training.
    func trainingDays(from first: LocalDate, through last: LocalDate) throws -> Set<LocalDate>
    func nights(from first: LocalDate, through last: LocalDate) throws -> [NightlyRecovery]
    func overrides() throws -> [DedupOverride]
    /// The held peaks of every cached training.
    func workoutPeaks() throws -> [WorkoutPeak]
    /// Workouts of the day and a day around it, and the heart rate covering them (`MetricsEngine.compute`).
    func dayInput(_ day: LocalDate) throws -> (workouts: [Workout], heartRates: [HeartRateSample])
    func heartRates(in interval: DateInterval) throws -> [HeartRateSample]
    /// The max heart rate each cached day was computed with.
    func usedMaxHeartRates() throws -> [LocalDate: Double]
    /// Replaces the day's daily load (removed when `load` is nil) and trainings.
    func save(_ day: DerivedDay) throws
}

/// Everything cached for one day.
public struct DerivedDay: Hashable, Sendable {
    public struct Load: Hashable, Sendable {
        public var trimp: Double
        public var exertion: Double
        /// Held peaks of the day's trainings.
        public var peaks: [Double]
        /// Lowest heart rate of the night that ended on the day.
        public var nadir: NightNadir?
    }

    public var day: LocalDate
    /// nil before all-day heart rate exists: such a day only has its trainings (`DerivedDays`).
    public var load: Load?
    public var trainings: [Training]
    /// The max heart rate the day was computed with.
    public var maxHeartRate: Double
}

/// Recomputes and caches daily loads, peaks and trainings (DECISIONS.md, 8).
public struct LoadRecomputer: Sendable {
    public var engine: MetricsEngine

    public init(engine: MetricsEngine) {
        self.engine = engine
    }

    /// Recomputes `days` oldest first, so each day's max heart rate sees the peaks before it and its own. Days before
    /// all-day heart rate get only their trainings, and only those with a recording or cached training are looked at,
    /// so ten years of nights stay cheap.
    ///
    /// Returns the days whose stored max heart rate the changed peaks moved, the given ones included (a segment's
    /// early days used the bridge before its later peaks were known). Recomputing those changes no peak, so a
    /// second call returns nothing.
    public func recompute(_ days: Set<LocalDate>, today: LocalDate, in store: some DerivedStoreAccess) throws -> Set<LocalDate> {
        let derived = DerivedDays(days, allDayHeartRateFrom: try store.allDayHeartRateDay(), today: today)
        let ordered = (derived.trainingsOnly + derived.full).sorted()
        guard let first = ordered.first, let last = ordered.last else { return [] }
        let fullDays = Set(derived.full)
        let withTrainings = try store.trainingDays(from: first, through: last)
        let nights = engine.resolvedNights(try store.nights(from: first.adding(days: -31), through: last))
        let overrides = try store.overrides()
        let peaksBefore = try store.workoutPeaks()
        var peaksByDay = Dictionary(grouping: peaksBefore, by: \.day)
        for day in ordered where fullDays.contains(day) || withTrainings.contains(day) {
            let input = try store.dayInput(day)
            let others = peaksByDay.filter { $0.key != day }.values.flatMap { $0 }
            var used = 0.0
            let result = engine.compute(day: day, workouts: input.workouts, heartRates: input.heartRates, overrides: overrides) { dayPeaks in
                let bounds = engine.bounds(nights: nights, asOf: day, workoutPeaks: others + dayPeaks)
                used = bounds.max
                return bounds
            }
            let dayPeaks = engine.workoutPeaks(result)
            peaksByDay[day] = dayPeaks
            var load: DerivedDay.Load?
            if fullDays.contains(day) {
                let nadir = try nights.first { $0.night == day }.flatMap { night in
                    engine.nightNadir(night, heartRates: try store.heartRates(in: DateInterval(start: night.recovery.sleepStart,
                                                                                               end: max(night.recovery.sleepStart, night.recovery.sleepEnd))))
                }
                load = DerivedDay.Load(trimp: result.exertion.trimp, exertion: result.exertion.exertion, peaks: dayPeaks.map(\.bpm), nadir: nadir)
            }
            try store.save(DerivedDay(day: day, load: load, trainings: result.workouts.map(\.training), maxHeartRate: used))
        }

        let peaksAfter = peaksByDay.values.flatMap { $0 }
        guard Self.sorted(peaksBefore) != Self.sorted(peaksAfter) else { return [] }
        return engine.staleMaxHeartRateDays(used: try store.usedMaxHeartRates(), peaks: peaksAfter)
    }

    private static func sorted(_ peaks: [WorkoutPeak]) -> [WorkoutPeak] {
        peaks.sorted { ($0.day, $0.bpm) < ($1.day, $1.bpm) }
    }
}
