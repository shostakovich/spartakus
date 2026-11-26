import Foundation
import SwiftData
import StrainCore

@ModelActor
actor DataStore: CanonicalStore {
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
        }
        return touched
    }

    private func delete(_ deletion: Deletion) throws -> Set<LocalDate> {
        let keys = deletion.sources.map { SourceRef(source: $0, recordID: deletion.recordID).description }
        var touched = Set<LocalDate>()
        for record in try modelContext.fetch(FetchDescriptor<WorkoutRecord>(predicate: #Predicate { keys.contains($0.key) })) {
            touched.insert(LocalDate(record.start, in: timeZone))
            modelContext.delete(record)
        }
        for record in try modelContext.fetch(FetchDescriptor<HeartRateRecord>(predicate: #Predicate { keys.contains($0.key) })) {
            touched.insert(LocalDate(record.timestamp, in: timeZone))
            modelContext.delete(record)
        }
        for record in try modelContext.fetch(FetchDescriptor<NightRecord>(predicate: #Predicate { keys.contains($0.key) })) {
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

    func earliestDataDay() throws -> LocalDate? {
        var descriptor = FetchDescriptor<HeartRateRecord>(sortBy: [SortDescriptor(\.timestamp)])
        descriptor.fetchLimit = 1
        let firstHR = try modelContext.fetch(descriptor).first?.timestamp
        var nightDescriptor = FetchDescriptor<NightRecord>(sortBy: [SortDescriptor(\.sleepEnd)])
        nightDescriptor.fetchLimit = 1
        let firstNight = try modelContext.fetch(nightDescriptor).first?.sleepEnd
        return [firstHR, firstNight].compactMap { $0 }.min().map { LocalDate($0, in: timeZone) }
    }

    // MARK: Derived metrics

    /// Recomputes and caches daily TRIMP/strain for the given days.
    func recomputeLoads(days: Set<LocalDate>, engine: MetricsEngine) throws {
        let today = LocalDate(.now, in: timeZone)
        let sorted = days.filter { $0 <= today }.sorted()
        guard let first = sorted.first, let last = sorted.last else { return }
        let nights = engine.resolvedNights(try self.nights(from: first.adding(days: -31), through: last))
        let overrides = try overrides()
        for day in sorted {
            let input = try dayInput(day)
            let result = engine.compute(day: day, workouts: input.workouts, heartRates: input.heartRates,
                                        overrides: overrides, bounds: engine.bounds(nights: nights, asOf: day))
            let key = day.description
            try modelContext.delete(model: DailyLoadRecord.self, where: #Predicate { $0.day == key })
            modelContext.insert(DailyLoadRecord(day: day, trimp: result.strain.trimp, strain: result.strain.strain))
        }
        try modelContext.save()
    }

    func dashboard(for day: LocalDate, engine: MetricsEngine) throws -> Dashboard {
        let input = try dayInput(day)
        let nights = try nights(from: day.adding(days: -(engine.settings.recovery.baselineDays + 1)), through: day)
        let loads = try dailyLoads().map(\.load).filter { $0.day < day }
        return engine.dashboard(day: day, workouts: input.workouts, heartRates: input.heartRates,
                                overrides: try overrides(), nights: nights, loads: loads)
    }

    func workoutDetail(clusterID: String, day: LocalDate, engine: MetricsEngine) throws -> WorkoutDetail? {
        let input = try dayInput(day)
        return engine.workoutDetail(clusterID: clusterID, workouts: input.workouts, heartRates: input.heartRates,
                                    overrides: try overrides(), nights: try nights(from: day.adding(days: -31), through: day))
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
            heartRates: try heartRates(in: interval)
        )
    }

    func dataDays() async throws -> ClosedRange<LocalDate>? {
        let today = LocalDate(.now, in: timeZone)
        return try earliestDataDay().map { min($0, today)...today }
    }

    func uploadedHashes() async throws -> [LocalDate: String] {
        let records = try modelContext.fetch(FetchDescriptor<UploadedPackageRecord>())
        return Dictionary(records.compactMap { record in LocalDate(isoString: record.day).map { ($0, record.contentHash) } },
                          uniquingKeysWith: { _, last in last })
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
