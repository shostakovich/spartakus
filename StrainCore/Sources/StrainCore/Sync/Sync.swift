import Foundation

public enum RecordKind: String, Codable, Sendable, CaseIterable {
    case workout
    case heartRate
    case night
    case activity
    case vital
}

/// Records of `sources` and `kind` inside the window that are not part of the batch get deleted.
public struct ReplaceScope: Hashable, Sendable {
    public var sources: Set<DataSource>
    public var kind: RecordKind
    public var interval: DateInterval

    public init(sources: Set<DataSource>, kind: RecordKind, interval: DateInterval) {
        self.sources = sources
        self.kind = kind
        self.interval = interval
    }
}

public struct ImportBatch: Sendable, Hashable {
    public var workouts: [Workout]
    public var heartRates: [HeartRateSample]
    public var nights: [NightlyRecovery]
    public var activities: [DailyActivity]
    public var vitals: [VitalSample]
    public var deleted: [Deletion]
    public var replacing: [ReplaceScope]

    public init(workouts: [Workout] = [], heartRates: [HeartRateSample] = [], nights: [NightlyRecovery] = [],
                activities: [DailyActivity] = [], vitals: [VitalSample] = [], deleted: [Deletion] = [], replacing: [ReplaceScope] = []) {
        self.workouts = workouts
        self.heartRates = heartRates
        self.nights = nights
        self.activities = activities
        self.vitals = vitals
        self.deleted = deleted
        self.replacing = replacing
    }

    public var recordCount: Int {
        workouts.count + heartRates.count + nights.count + activities.count + vitals.count + deleted.count
    }

    /// Days whose vitals changed. Kept apart from `affectedDays`: vitals reach back years and don't change
    /// strain or load, so they only matter for day packages.
    public var vitalDays: Set<LocalDate> { Set(vitals.map(\.day)) }

    public func affectedDays(in timeZone: TimeZone) -> Set<LocalDate> {
        var days = Set<LocalDate>()
        func add(_ interval: DateInterval) {
            days.formUnion(LocalDate.range(LocalDate(interval.start, in: timeZone), through: LocalDate(interval.end, in: timeZone)))
        }
        workouts.forEach { add($0.interval) }
        heartRates.forEach { days.insert(LocalDate($0.timestamp, in: timeZone)) }
        nights.forEach { days.insert($0.night) }
        activities.forEach { days.insert($0.day) }
        replacing.forEach { add($0.interval) }
        return days
    }
}

public struct SyncAnchor: Codable, Sendable, Hashable {
    public var tokens: [String: Data]
    public var lastSync: Date?

    public init(tokens: [String: Data] = [:], lastSync: Date? = nil) {
        self.tokens = tokens
        self.lastSync = lastSync
    }
}

public struct ImportResult: Sendable {
    public var batch: ImportBatch
    public var anchor: SyncAnchor

    public init(batch: ImportBatch, anchor: SyncAnchor) {
        self.batch = batch
        self.anchor = anchor
    }
}

public protocol SourceImporter: Sendable {
    var id: String { get }
    func importChanges(since anchor: SyncAnchor?) async throws -> ImportResult
}

public protocol CanonicalStore: Sendable {
    func anchor(for importerID: String) async throws -> SyncAnchor?
    /// Applies replace scopes, deletions and upserts atomically, then saves the anchor.
    /// Returns days touched by deleted records.
    func apply(_ batch: ImportBatch, anchor: SyncAnchor, importerID: String) async throws -> Set<LocalDate>
}

public struct SyncReport: Sendable, Hashable {
    public var recordCounts: [String: Int] = [:]
    public var failures: [String: String] = [:]
    public var affectedDays: Set<LocalDate> = []
    /// Days with changed vitals only (see `ImportBatch.vitalDays`).
    public var vitalDays: Set<LocalDate> = []

    public init() {}
}

public actor SyncCoordinator {
    private let importers: [any SourceImporter]
    private let store: any CanonicalStore
    private let timeZone: TimeZone

    public init(importers: [any SourceImporter], store: any CanonicalStore, timeZone: TimeZone = .current) {
        self.importers = importers
        self.store = store
        self.timeZone = timeZone
    }

    public func sync(fullResync: Bool = false) async -> SyncReport {
        var report = SyncReport()
        for importer in importers {
            do {
                let anchor = fullResync ? nil : try await store.anchor(for: importer.id)
                let result = try await importer.importChanges(since: anchor)
                let deletedDays = try await store.apply(result.batch, anchor: result.anchor, importerID: importer.id)
                report.recordCounts[importer.id] = result.batch.recordCount
                report.affectedDays.formUnion(result.batch.affectedDays(in: timeZone))
                report.affectedDays.formUnion(deletedDays)
                report.vitalDays.formUnion(result.batch.vitalDays)
            } catch {
                report.failures[importer.id] = String(describing: error)
            }
        }
        return report
    }
}

/// A deleted record. HealthKit only reports the UUID, so a deletion may match several sources.
public struct Deletion: Hashable, Sendable {
    public var sources: Set<DataSource>
    public var recordID: String

    public init(sources: Set<DataSource>, recordID: String) {
        self.sources = sources
        self.recordID = recordID
    }

    public init(_ ref: SourceRef) {
        self.init(sources: [ref.source], recordID: ref.recordID)
    }

    public static func healthKit(uuid: String) -> Deletion {
        Deletion(sources: Set(DataSource.allCases.filter(\.isHealthKit)), recordID: uuid)
    }
}

/// Nights reach back much further than heart rate: they are cheap (one per day) and carry resting HR and HRV
/// for trends. An importer fetches the older ones once and records how far back it went in its anchor.
public struct NightBackfill: Hashable, Sendable {
    static let tokenKey = "nightsBackfilledFrom"

    /// First day to fetch.
    public var from: LocalDate
    /// Last day to fetch (the day before the regular history starts).
    public var through: LocalDate

    /// nil when the anchor already reaches back to `today − historyDays`.
    public static func pending(tokens: [String: Data], today: LocalDate, historyDays: Int, regularHistoryDays: Int) -> NightBackfill? {
        let target = today.adding(days: -historyDays)
        let through = today.adding(days: -regularHistoryDays - 1)
        guard target <= through else { return nil }
        if let done = tokens[tokenKey].flatMap({ LocalDate(isoString: String(decoding: $0, as: UTF8.self)) }), done <= target { return nil }
        return NightBackfill(from: target, through: through)
    }

    public static func markDone(_ tokens: inout [String: Data], today: LocalDate, historyDays: Int) {
        tokens[tokenKey] = Data(today.adding(days: -historyDays).description.utf8)
    }

    public func interval(in timeZone: TimeZone) -> DateInterval {
        DateInterval(start: from.startDate(in: timeZone), end: through.adding(days: 1).startDate(in: timeZone))
    }

    /// Consecutive ranges of at most `days` days, oldest first.
    public func chunks(days: Int) -> [ClosedRange<LocalDate>] {
        stride(from: 0, through: from.days(until: through), by: days).map { offset in
            let start = from.adding(days: offset)
            return start...min(through, start.adding(days: days - 1))
        }
    }
}
