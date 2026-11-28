import Foundation
import SwiftData
import StrainCore

/// SwiftData's `@ModelActor` runs its work on the main thread (measured on macOS 27), so a sync that imports and
/// recomputes many days froze the UI. This actor has the same model executor but its own serial queue.
actor DataStore: ModelActor, CanonicalStore {
    nonisolated let modelExecutor: any ModelExecutor
    nonisolated let modelContainer: ModelContainer
    private nonisolated let queue = DispatchSerialQueue(label: "de.rocu.spartakus.store", qos: .userInitiated)

    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
        modelExecutor = DefaultSerialModelExecutor(modelContext: ModelContext(modelContainer))
    }

    private var timeZone: TimeZone { .current }

    // MARK: CanonicalStore

    func anchor(for importerID: String) async throws -> SyncAnchor? {
        let records = try modelContext.fetch(FetchDescriptor<AnchorRecord>(predicate: #Predicate { $0.importerID == importerID }))
        return try records.first.map { try JSONDecoder().decode(SyncAnchor.self, from: $0.payload) }
    }

    func apply(_ batch: ImportBatch, anchor: SyncAnchor, importerID: String) async throws -> Set<LocalDate> {
        var touched = Set<LocalDate>()
        for scope in batch.replacing {
            touched.formUnion(try replace(scope, keeping: batch))
        }
        for deletion in batch.deleted {
            touched.formUnion(try delete(deletion))
        }
        for workout in batch.workouts { modelContext.insert(WorkoutRecord(workout)) }
        for sample in batch.heartRates { modelContext.insert(HeartRateRecord(sample)) }
        for night in batch.nights { modelContext.insert(try NightRecord(night)) }
        for activity in batch.activities { modelContext.insert(ActivityRecord(activity, timeZone: timeZone)) }
        for vital in batch.vitals { modelContext.insert(VitalRecord(vital)) }
        for session in batch.mindful { modelContext.insert(MindfulRecord(session)) }
        for sample in batch.daylight { modelContext.insert(DaylightRecord(sample)) }
        modelContext.insert(try AnchorRecord(importerID: importerID, anchor: anchor))
        try modelContext.save()
        return touched
    }

    private func replace(_ scope: ReplaceScope, keeping batch: ImportBatch) throws -> Set<LocalDate> {
        let sources = scope.sources.map(\.rawValue)
        let start = scope.interval.start, end = scope.interval.end
        var touched = Set<LocalDate>()
        switch scope.kind {
        case .workout:
            let keep = Set(batch.workouts.map(\.ref.description))
            for record in try modelContext.fetch(FetchDescriptor<WorkoutRecord>(predicate: #Predicate {
                sources.contains($0.sourceRaw) && $0.start >= start && $0.start < end
            })) where !keep.contains(record.key) {
                touched.insert(LocalDate(record.start, in: timeZone))
                record.workout.map { _ = touched.insert($0.localDay(fallback: timeZone)) }
                modelContext.delete(record)
            }
        case .heartRate:
            let keep = Set(batch.heartRates.map(\.ref.description))
            for record in try modelContext.fetch(FetchDescriptor<HeartRateRecord>(predicate: #Predicate {
                sources.contains($0.sourceRaw) && $0.timestamp >= start && $0.timestamp < end
            })) where !keep.contains(record.key) {
                touched.insert(LocalDate(record.timestamp, in: timeZone))
                modelContext.delete(record)
            }
        case .night:
            let keep = Set(batch.nights.map(\.ref.description))
            for record in try modelContext.fetch(FetchDescriptor<NightRecord>(predicate: #Predicate {
                sources.contains($0.sourceRaw) && $0.sleepEnd >= start && $0.sleepEnd < end
            })) where !keep.contains(record.key) {
                LocalDate(isoString: record.night).map { _ = touched.insert($0) }
                modelContext.delete(record)
            }
        case .activity:
            let keep = Set(batch.activities.map(\.ref.description))
            for record in try modelContext.fetch(FetchDescriptor<ActivityRecord>(predicate: #Predicate {
                sources.contains($0.sourceRaw) && $0.dayStart >= start && $0.dayStart < end
            })) where !keep.contains(record.key) {
                modelContext.delete(record)
            }
        case .vital:
            let keep = Set(batch.vitals.map(\.ref.description))
            for record in try modelContext.fetch(FetchDescriptor<VitalRecord>(predicate: #Predicate {
                sources.contains($0.sourceRaw) && $0.date >= start && $0.date < end
            })) where !keep.contains(record.key) {
                LocalDate(isoString: record.day).map { _ = touched.insert($0) }
                modelContext.delete(record)
            }
        case .mindful:
            let keep = Set(batch.mindful.map(\.ref.description))
            for record in try modelContext.fetch(FetchDescriptor<MindfulRecord>(predicate: #Predicate {
                sources.contains($0.sourceRaw) && $0.start >= start && $0.start < end
            })) where !keep.contains(record.key) {
                LocalDate(isoString: record.day).map { _ = touched.insert($0) }
                modelContext.delete(record)
            }
        case .daylight:
            let keep = Set(batch.daylight.map(\.ref.description))
            for record in try modelContext.fetch(FetchDescriptor<DaylightRecord>(predicate: #Predicate {
                sources.contains($0.sourceRaw) && $0.start >= start && $0.start < end
            })) where !keep.contains(record.key) {
                LocalDate(isoString: record.day).map { _ = touched.insert($0) }
                modelContext.delete(record)
            }
        }
        return touched
    }

    private func delete(_ deletion: Deletion) throws -> Set<LocalDate> {
        let keys = deletion.sources.map { SourceRef(source: $0, recordID: deletion.recordID).description }
        var touched = Set<LocalDate>()
        for record in try modelContext.fetch(FetchDescriptor<WorkoutRecord>(predicate: #Predicate { keys.contains($0.key) })) {
            touched.insert(LocalDate(record.start, in: timeZone))
            record.workout.map { _ = touched.insert($0.localDay(fallback: timeZone)) }
            modelContext.delete(record)
        }
        for record in try modelContext.fetch(FetchDescriptor<HeartRateRecord>(predicate: #Predicate { keys.contains($0.key) })) {
            touched.insert(LocalDate(record.timestamp, in: timeZone))
            modelContext.delete(record)
        }
        for record in try modelContext.fetch(FetchDescriptor<NightRecord>(predicate: #Predicate { keys.contains($0.key) })) {
            modelContext.delete(record)
        }
        for record in try modelContext.fetch(FetchDescriptor<VitalRecord>(predicate: #Predicate { keys.contains($0.key) })) {
            LocalDate(isoString: record.day).map { _ = touched.insert($0) }
            modelContext.delete(record)
        }
        for record in try modelContext.fetch(FetchDescriptor<MindfulRecord>(predicate: #Predicate { keys.contains($0.key) })) {
            LocalDate(isoString: record.day).map { _ = touched.insert($0) }
            modelContext.delete(record)
        }
        for record in try modelContext.fetch(FetchDescriptor<DaylightRecord>(predicate: #Predicate { keys.contains($0.key) })) {
            LocalDate(isoString: record.day).map { _ = touched.insert($0) }
            modelContext.delete(record)
        }
        return touched
    }

    func resetAnchors() throws {
        try modelContext.delete(model: AnchorRecord.self)
        try modelContext.save()
    }

    func deleteAll(of source: DataSource) throws {
        let raw = source.rawValue
        try modelContext.delete(model: WorkoutRecord.self, where: #Predicate { $0.sourceRaw == raw })
        try modelContext.delete(model: HeartRateRecord.self, where: #Predicate { $0.sourceRaw == raw })
        try modelContext.delete(model: NightRecord.self, where: #Predicate { $0.sourceRaw == raw })
        try modelContext.delete(model: ActivityRecord.self, where: #Predicate { $0.sourceRaw == raw })
        try modelContext.delete(model: VitalRecord.self, where: #Predicate { $0.sourceRaw == raw })
        try modelContext.delete(model: MindfulRecord.self, where: #Predicate { $0.sourceRaw == raw })
        try modelContext.delete(model: DaylightRecord.self, where: #Predicate { $0.sourceRaw == raw })
        try modelContext.save()
        // A recompute only reaches back to the earliest data left, so older trainings would stay cached.
        if let first = try earliestDataDay()?.description {
            try modelContext.delete(model: TrainingRecord.self, where: #Predicate { $0.day < first })
        } else {
            try modelContext.delete(model: TrainingRecord.self)
        }
        try modelContext.save()
    }

    // MARK: Queries

    func workouts(in interval: DateInterval) throws -> [Workout] {
        let start = interval.start, end = interval.end
        return try modelContext.fetch(FetchDescriptor<WorkoutRecord>(predicate: #Predicate { $0.end > start && $0.start < end }))
            .compactMap(\.workout)
    }

    func heartRates(in interval: DateInterval) throws -> [HeartRateSample] {
        let start = interval.start, end = interval.end
        return try modelContext.fetch(FetchDescriptor<HeartRateRecord>(predicate: #Predicate { $0.timestamp >= start && $0.timestamp < end }))
            .compactMap(\.sample)
    }

    func nights(from first: LocalDate, through last: LocalDate) throws -> [NightlyRecovery] {
        let lower = first.description, upper = last.description
        return try modelContext.fetch(FetchDescriptor<NightRecord>(predicate: #Predicate { $0.night >= lower && $0.night <= upper }))
            .compactMap(\.recovery)
    }

    func vitals(from first: LocalDate, through last: LocalDate) throws -> [VitalSample] {
        let lower = first.description, upper = last.description
        return try modelContext.fetch(FetchDescriptor<VitalRecord>(predicate: #Predicate { $0.day >= lower && $0.day <= upper }))
            .compactMap(\.vital)
    }

    func allVitals() throws -> [VitalSample] {
        try modelContext.fetch(FetchDescriptor<VitalRecord>()).compactMap(\.vital)
    }

    func mindful(from first: LocalDate, through last: LocalDate) throws -> [MindfulSession] {
        let lower = first.description, upper = last.description
        return try modelContext.fetch(FetchDescriptor<MindfulRecord>(predicate: #Predicate { $0.day >= lower && $0.day <= upper }))
            .compactMap(\.session)
    }

    func daylight(from first: LocalDate, through last: LocalDate) throws -> [DaylightSample] {
        let lower = first.description, upper = last.description
        return try modelContext.fetch(FetchDescriptor<DaylightRecord>(predicate: #Predicate { $0.day >= lower && $0.day <= upper }))
            .compactMap(\.sample)
    }

    func allNights() throws -> [NightlyRecovery] {
        try modelContext.fetch(FetchDescriptor<NightRecord>()).compactMap(\.recovery)
    }

    /// Peaks of all workouts recomputed so far. Peaks don't depend on heart-rate bounds.
    func workoutPeaks() throws -> [WorkoutPeak] {
        try modelContext.fetch(FetchDescriptor<DailyLoadRecord>()).flatMap { record -> [WorkoutPeak] in
            guard let day = LocalDate(isoString: record.day) else { return [] }
            return (record.workoutPeaks ?? []).map { WorkoutPeak(day: day, bpm: $0) }
        }
    }

    /// False until every cached day carries its workout peaks, lowest night heart rate and trainings (stores from
    /// before medication phases, the journal or trainings).
    func hasDerivedMetrics() throws -> Bool {
        try !modelContext.fetch(FetchDescriptor<DailyLoadRecord>()).contains {
            $0.workoutPeaks == nil || ($0.nadirVersion ?? 0) < DailyLoadRecord.currentNadirVersion
                || ($0.trainingVersion ?? 0) < DailyLoadRecord.currentTrainingVersion
        }
    }

    func trainings(from first: LocalDate, through last: LocalDate) throws -> [Training] {
        let lower = first.description, upper = last.description
        return try modelContext.fetch(FetchDescriptor<TrainingRecord>(predicate: #Predicate { $0.day >= lower && $0.day <= upper },
                                                                      sortBy: [SortDescriptor(\.start)]))
            .compactMap(\.training)
    }

    func allTrainings() throws -> [Training] {
        try modelContext.fetch(FetchDescriptor<TrainingRecord>(sortBy: [SortDescriptor(\.start)])).compactMap(\.training)
    }

    /// Every cached training with its members' raw values, as JSON.
    func trainingExport() throws -> Data {
        let trainings = try modelContext.fetch(FetchDescriptor<TrainingRecord>()).compactMap(\.training)
        let recordings = try modelContext.fetch(FetchDescriptor<WorkoutRecord>()).compactMap(\.workout)
        return try TrainingExport(trainings: trainings, recordings: recordings, exportedAt: .now, timeZone: timeZone).json()
    }

    func activities(on day: LocalDate) throws -> [DailyActivity] {
        let key = day.description
        return try modelContext.fetch(FetchDescriptor<ActivityRecord>(predicate: #Predicate { $0.day == key })).compactMap(\.activity)
    }

    func overrides() throws -> [DedupOverride] {
        try loggedOverrides().map(\.override)
    }

    /// Ordered by creation time and id, the same order on every device.
    func loggedOverrides() throws -> [LoggedOverride] {
        let records = try modelContext.fetch(FetchDescriptor<OverrideRecord>(sortBy: [SortDescriptor(\.sequence)]))
        var changed = false
        for record in records where (record.uuid ?? "").isEmpty {
            record.uuid = UUID().uuidString
            changed = true
        }
        if changed { try modelContext.save() }
        return OverrideLog.merge(records.compactMap(\.logged), [])
    }

    func addOverride(_ override: DedupOverride) throws {
        let last = try modelContext.fetch(FetchDescriptor<OverrideRecord>(sortBy: [SortDescriptor(\.sequence, order: .reverse)])).first
        modelContext.insert(try OverrideRecord(sequence: (last?.sequence ?? 0) + 1, override: override))
        try modelContext.save()
    }

    /// Adds overrides made on other devices. Returns true when something was new.
    func mergeOverrides(_ remote: [LoggedOverride]) throws -> Bool {
        let known = Set(try loggedOverrides().map(\.id))
        let new = remote.filter { !known.contains($0.id) }
        for entry in new { modelContext.insert(try OverrideRecord(entry)) }
        if !new.isEmpty { try modelContext.save() }
        return !new.isEmpty
    }

    func dailyLoads() throws -> [(load: DailyLoad, strain: Double)] {
        try modelContext.fetch(FetchDescriptor<DailyLoadRecord>(sortBy: [SortDescriptor(\.day)])).compactMap { record in
            LocalDate(isoString: record.day).map { (DailyLoad(day: $0, trimp: record.trimp), record.strain) }
        }
    }

    /// The day from which all-day heart rate exists: before it the store only has heart rate inside old trainings.
    func allDayHeartRateDay() throws -> LocalDate? {
        let workout = HeartRateContext.workout.rawValue
        var descriptor = FetchDescriptor<HeartRateRecord>(predicate: #Predicate { $0.contextRaw != workout },
                                                          sortBy: [SortDescriptor(\.timestamp)])
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first.map { LocalDate($0.timestamp, in: timeZone) }
    }

    func firstAllDayHeartRate(of source: DataSource) throws -> Date? {
        let workout = HeartRateContext.workout.rawValue, raw = source.rawValue
        var descriptor = FetchDescriptor<HeartRateRecord>(predicate: #Predicate { $0.sourceRaw == raw && $0.contextRaw != workout },
                                                          sortBy: [SortDescriptor(\.timestamp)])
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first?.timestamp
    }

    /// The first heart rate, night or training; training history reaches back before the other two.
    func earliestDataDay() throws -> LocalDate? {
        var descriptor = FetchDescriptor<HeartRateRecord>(sortBy: [SortDescriptor(\.timestamp)])
        descriptor.fetchLimit = 1
        let firstHR = try modelContext.fetch(descriptor).first?.timestamp
        var nightDescriptor = FetchDescriptor<NightRecord>(sortBy: [SortDescriptor(\.sleepEnd)])
        nightDescriptor.fetchLimit = 1
        let firstNight = try modelContext.fetch(nightDescriptor).first?.sleepEnd
        var workoutDescriptor = FetchDescriptor<WorkoutRecord>(sortBy: [SortDescriptor(\.start)])
        workoutDescriptor.fetchLimit = 1
        let firstWorkout = try modelContext.fetch(workoutDescriptor).first?.start
        return [firstHR, firstNight, firstWorkout].compactMap { $0 }.min().map { LocalDate($0, in: timeZone) }
    }

    // MARK: Derived metrics

    /// Recomputes and caches daily TRIMP/strain, workout peaks and trainings for the given days. When the new peaks change
    /// a phase's max HR estimate, the other days of that phase are recomputed too.
    /// Days before all-day heart rate exists only get their trainings (`DerivedDays`); nights reach back years.
    func recomputeLoads(days: Set<LocalDate>, engine: MetricsEngine) throws {
        let today = LocalDate(.now, in: timeZone)
        let allDayFrom = try allDayHeartRateDay()
        let derived = DerivedDays(days, allDayHeartRateFrom: allDayFrom, today: today)
        guard let first = (derived.trainingsOnly + derived.full).min(), let last = (derived.trainingsOnly + derived.full).max() else { return }
        let nights = engine.resolvedNights(try self.nights(from: first.adding(days: -31), through: last))
        let overrides = try overrides()
        let peaksBefore = try workoutPeaks()
        try recomputeTrainings(on: derived.trainingsOnly, engine: engine, nights: nights, overrides: overrides, workoutPeaks: peaksBefore)
        var peaksByDay = Dictionary(grouping: peaksBefore, by: \.day)
        for day in derived.full {
            let input = try dayInput(day)
            let peaks = peaksByDay.values.flatMap { $0 }
            let result = engine.compute(day: day, workouts: input.workouts, heartRates: input.heartRates,
                                        overrides: overrides, bounds: engine.bounds(nights: nights, asOf: day, workoutPeaks: peaks))
            let dayPeaks = engine.workoutPeaks(result)
            peaksByDay[day] = dayPeaks
            let nadir = try nights.first { $0.night == day }.flatMap { night in
                engine.nightNadir(night, heartRates: try heartRates(in: DateInterval(start: night.recovery.sleepStart, end: night.recovery.sleepEnd)))
            }
            let key = day.description
            try modelContext.delete(model: DailyLoadRecord.self, where: #Predicate { $0.day == key })
            modelContext.insert(DailyLoadRecord(day: day, trimp: result.strain.trimp, strain: result.strain.strain,
                                                workoutPeaks: dayPeaks.map(\.bpm), nadir: nadir))
            try replaceTrainings(on: day, with: result)
        }
        try modelContext.save()

        guard let earliest = allDayFrom else { return }
        let peaksAfter = peaksByDay.values.flatMap { $0 }
        let stale = engine.schedule.segments.filter { segment in
            engine.maxHeartRate(in: segment, workoutPeaks: peaksBefore).value != engine.maxHeartRate(in: segment, workoutPeaks: peaksAfter).value
        }
        guard !stale.isEmpty else { return }
        let redo = stale.flatMap { segment in
            LocalDate.range(max(segment.start ?? earliest, earliest), through: min(segment.end ?? today, today))
        }
        try recomputeLoads(days: Set(redo), engine: engine)
    }

    /// Old days: trainings with their effort, bounded by the peaks of the cached days, but no daily load.
    /// Only days that have or had a training are looked at, so ten years of nights stay cheap.
    private func recomputeTrainings(on days: [LocalDate], engine: MetricsEngine, nights: [ResolvedNight],
                                    overrides: [DedupOverride], workoutPeaks: [WorkoutPeak]) throws {
        guard let first = days.first, let last = days.last else { return }
        let candidates = try trainingDays(from: first, through: last)
        for day in days where candidates.contains(day) {
            let input = try dayInput(day)
            let result = engine.compute(day: day, workouts: input.workouts, heartRates: input.heartRates, overrides: overrides,
                                        bounds: engine.bounds(nights: nights, asOf: day, workoutPeaks: workoutPeaks))
            let key = day.description
            try modelContext.delete(model: DailyLoadRecord.self, where: #Predicate { $0.day == key })
            try replaceTrainings(on: day, with: result)
        }
    }

    /// Days with a recording (a cluster may belong to the day before or after its start) or a cached training.
    private func trainingDays(from first: LocalDate, through last: LocalDate) throws -> Set<LocalDate> {
        let interval = DateInterval(start: first.startDate(in: timeZone), end: last.adding(days: 1).startDate(in: timeZone))
        var days = Set<LocalDate>()
        for workout in try workouts(in: interval) {
            let day = LocalDate(workout.start, in: timeZone)
            days.formUnion([day.adding(days: -1), day, day.adding(days: 1)])
        }
        let lower = first.description, upper = last.description
        for record in try modelContext.fetch(FetchDescriptor<TrainingRecord>(predicate: #Predicate { $0.day >= lower && $0.day <= upper })) {
            LocalDate(isoString: record.day).map { _ = days.insert($0) }
        }
        return days
    }

    private func replaceTrainings(on day: LocalDate, with result: DayComputation) throws {
        let key = day.description
        try modelContext.delete(model: TrainingRecord.self, where: #Predicate { $0.day == key })
        for summary in result.workouts { modelContext.insert(try TrainingRecord(summary.training)) }
    }

    func dashboard(for day: LocalDate, engine: MetricsEngine) throws -> Dashboard {
        let input = try dayInput(day)
        // Baselines for the HRV status chart (four weeks) and the seven nights on the recovery page.
        let nights = try nights(from: day.adding(days: -engine.nightHistoryDays), through: day)
        let loads = try dailyLoads().map(\.load).filter { $0.day < day }
        let lastNight = nights.filter { $0.night == day }.max { $0.sleepDuration < $1.sleepDuration }
        let nightHeartRates = try lastNight.map { try heartRates(in: DateInterval(start: $0.sleepStart, end: max($0.sleepStart, $0.sleepEnd))) } ?? []
        return engine.dashboard(day: day, workouts: input.workouts, heartRates: input.heartRates,
                                overrides: try overrides(), nights: nights, loads: loads, workoutPeaks: try workoutPeaks(),
                                nightHeartRates: nightHeartRates,
                                hasDayValues: DerivedDays.hasDayValues(day, allDayHeartRateFrom: try allDayHeartRateDay()))
    }

    // MARK: Journal

    func journal() throws -> Journal {
        Journal(entries: try modelContext.fetch(FetchDescriptor<JournalEntryRecord>()).compactMap(\.entry),
                customTags: try modelContext.fetch(FetchDescriptor<JournalTagRecord>()).compactMap(\.tag))
    }

    /// Stores the merge of the local journal and `other`. Returns the merged journal.
    @discardableResult
    func merge(journal other: Journal) throws -> Journal {
        let local = try journal()
        let merged = Journal.merge(local, other)
        guard merged != local else { return local }
        for (day, entry) in merged.entries where local.entry(on: day) != entry {
            let key = day.description
            try modelContext.delete(model: JournalEntryRecord.self, where: #Predicate { $0.day == key })
            modelContext.insert(try JournalEntryRecord(entry))
        }
        for (id, tag) in merged.customTags where local.customTags[id] != tag {
            try modelContext.delete(model: JournalTagRecord.self, where: #Predicate { $0.id == id })
            modelContext.insert(try JournalTagRecord(tag))
        }
        try modelContext.save()
        return merged
    }

    // MARK: Goals

    func goals() throws -> GoalSet {
        GoalSet(try modelContext.fetch(FetchDescriptor<GoalRecord>()).compactMap(\.goal))
    }

    /// Stores the merge of the local goals and `other`. Returns the merged goals.
    @discardableResult
    func merge(goals other: GoalSet) throws -> GoalSet {
        let local = try goals()
        let merged = GoalSet.merge(local, other)
        guard merged != local else { return local }
        for (id, goal) in merged.goals where local.goal(id: id) != goal {
            try modelContext.delete(model: GoalRecord.self, where: #Predicate { $0.id == id })
            modelContext.insert(try GoalRecord(goal))
        }
        try modelContext.save()
        return merged
    }

    /// Everything the impact analysis needs, the whole history.
    func journalInput(engine: MetricsEngine) throws -> JournalHistoryInput {
        let records = try modelContext.fetch(FetchDescriptor<DailyLoadRecord>())
        let nadirs = Dictionary(records.compactMap { record in
            LocalDate(isoString: record.day).flatMap { day in record.nadir.map { (day, $0) } }
        }, uniquingKeysWith: { first, _ in first })
        let workouts = try modelContext.fetch(FetchDescriptor<WorkoutRecord>()).compactMap(\.workout)
        return JournalHistoryInput(
            nights: try allNights(), loads: try dailyLoads().map(\.load),
            clusters: engine.clusters(workouts, overrides: try overrides()),
            mindful: try modelContext.fetch(FetchDescriptor<MindfulRecord>()).compactMap(\.session),
            nadirs: nadirs, journal: try journal()
        )
    }

    func workoutDetail(clusterID: String, day: LocalDate, engine: MetricsEngine) throws -> WorkoutDetail? {
        let input = try dayInput(day)
        return engine.workoutDetail(clusterID: clusterID, workouts: input.workouts, heartRates: input.heartRates,
                                    overrides: try overrides(), nights: try nights(from: day.adding(days: -31), through: day),
                                    workoutPeaks: try workoutPeaks())
    }

    func clusters(around day: LocalDate, engine: MetricsEngine) throws -> [WorkoutCluster] {
        engine.clusters(try dayInput(day).workouts, overrides: try overrides())
            .filter { $0.localDay(fallback: timeZone) == day }
    }

    private func dayInput(_ day: LocalDate) throws -> (workouts: [Workout], heartRates: [HeartRateSample]) {
        let interval = day.interval(in: timeZone)
        let workouts = try workouts(in: DateInterval(start: interval.start.addingTimeInterval(-86_400), end: interval.end.addingTimeInterval(86_400)))
        let hrStart = min(workouts.map(\.start).min() ?? interval.start, interval.start).addingTimeInterval(-900)
        let hrEnd = max(workouts.map(\.end).max() ?? interval.end, interval.end)
        return (workouts, try heartRates(in: DateInterval(start: hrStart, end: hrEnd)))
    }
}

extension DataStore: PackageSourceData {
    func dayRecords(for day: LocalDate, timeZone: TimeZone) async throws -> DayRecords {
        let interval = day.interval(in: timeZone)
        let start = interval.start, end = interval.end
        let nights = try modelContext.fetch(FetchDescriptor<NightRecord>(predicate: #Predicate { $0.sleepEnd >= start && $0.sleepEnd < end }))
        return DayRecords(
            workouts: try workouts(in: interval),
            nights: nights.compactMap(\.recovery),
            activities: try activities(on: day),
            heartRates: try heartRates(in: interval),
            vitals: try vitals(from: day, through: day),
            mindful: try mindful(from: day, through: day),
            daylight: try daylight(from: day, through: day)
        )
    }

    /// Vitals and daylight reach further back than heart rate and nights, so their days get packages too.
    func dataDays() async throws -> ClosedRange<LocalDate>? {
        let today = LocalDate(.now, in: timeZone)
        var descriptor = FetchDescriptor<VitalRecord>(sortBy: [SortDescriptor(\.day)])
        descriptor.fetchLimit = 1
        let firstVital = try modelContext.fetch(descriptor).first.flatMap { LocalDate(isoString: $0.day) }
        var daylightDescriptor = FetchDescriptor<DaylightRecord>(sortBy: [SortDescriptor(\.day)])
        daylightDescriptor.fetchLimit = 1
        let firstDaylight = try modelContext.fetch(daylightDescriptor).first.flatMap { LocalDate(isoString: $0.day) }
        return [try earliestDataDay(), firstVital, firstDaylight].compactMap { $0 }.min().map { min($0, today)...today }
    }

    func uploadedHashes() async throws -> [LocalDate: String] {
        let records = try modelContext.fetch(FetchDescriptor<UploadedPackageRecord>())
        return Dictionary(records.compactMap { record in LocalDate(isoString: record.day).map { ($0, record.contentHash) } },
                          uniquingKeysWith: { _, last in last })
    }

    /// Full resync: every day counts as never uploaded and goes up again, in portions.
    func resetUploadedHashes() throws {
        try modelContext.delete(model: UploadedPackageRecord.self)
        try modelContext.save()
    }

    func setUploadedHashes(_ hashes: [LocalDate: String]) async throws {
        for (day, hash) in hashes {
            let key = day.description
            try modelContext.delete(model: UploadedPackageRecord.self, where: #Predicate { $0.day == key })
            modelContext.insert(UploadedPackageRecord(day: day, contentHash: hash))
        }
        try modelContext.save()
    }
}
