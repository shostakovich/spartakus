import Foundation

public enum RecordKind: String, Codable, Sendable, CaseIterable {
    case workout
    case heartRate
    case night
    case activity
    case vital
    case mindful
    case daylight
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
    public var mindful: [MindfulSession]
    public var daylight: [DaylightSample]
    public var deleted: [Deletion]
    public var replacing: [ReplaceScope]

    public init(workouts: [Workout] = [], heartRates: [HeartRateSample] = [], nights: [NightlyRecovery] = [],
                activities: [DailyActivity] = [], vitals: [VitalSample] = [], mindful: [MindfulSession] = [],
                daylight: [DaylightSample] = [], deleted: [Deletion] = [], replacing: [ReplaceScope] = []) {
        self.workouts = workouts
        self.heartRates = heartRates
        self.nights = nights
        self.activities = activities
        self.vitals = vitals
        self.mindful = mindful
        self.daylight = daylight
        self.deleted = deleted
        self.replacing = replacing
    }

    public var recordCount: Int {
        workouts.count + heartRates.count + nights.count + activities.count + vitals.count + mindful.count + daylight.count + deleted.count
    }

    /// Days whose vitals, mindful sessions or daylight changed. Kept apart from `affectedDays`: they reach back years
    /// and don't change strain or load, so they only matter for day packages (and values derived on read).
    public var vitalDays: Set<LocalDate> { Set(vitals.map(\.day) + mindful.map(\.day) + daylight.map(\.day)) }

    public func affectedDays(in timeZone: TimeZone) -> Set<LocalDate> {
        var days = Set<LocalDate>()
        func add(_ interval: DateInterval) {
            days.formUnion(LocalDate.range(LocalDate(interval.start, in: timeZone), through: LocalDate(interval.end, in: timeZone)))
        }
        workouts.forEach {
            add($0.interval)
            days.insert($0.localDay(fallback: timeZone))
        }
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
    /// The oldest stored heart rate of `source` that is not workout heart rate.
    func firstAllDayHeartRate(of source: DataSource) async throws -> Date?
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

    /// Applies one history chunk: nights of every importer first, then trainings. Call repeatedly until
    /// `progressed` is false; stopping in between loses nothing.
    public func backfillStep() async -> BackfillStep {
        var step = BackfillStep()
        for backfill in HistoryBackfill.all {
            for importer in importers {
                guard let backfilling = importer as? any HistoryBackfilling else { continue }
                do {
                    let anchor = try await store.anchor(for: importer.id)
                    guard var result = try await backfilling.backfillChunk(backfill, since: anchor) else { continue }
                    result.batch.heartRates = try await withoutAllDayOverlap(result.batch.heartRates)
                    let deletedDays = try await store.apply(result.batch, anchor: result.anchor, importerID: importer.id)
                    step.progressed = true
                    step.kind = backfill.kind
                    step.affectedDays = result.batch.affectedDays(in: timeZone).union(deletedDays)
                    step.reachedBack = backfill.coveredFrom(result.anchor.tokens)
                    return step
                } catch {
                    step.failures[importer.id] = String(describing: error)
                }
            }
        }
        return step
    }

    /// Where all-day heart rate is stored, it already covers the trainings; workout heart rate there would count twice.
    private func withoutAllDayOverlap(_ samples: [HeartRateSample]) async throws -> [HeartRateSample] {
        var firstAllDay: [DataSource: Date] = [:]
        for source in Set(samples.map(\.source)) {
            firstAllDay[source] = try await store.firstAllDayHeartRate(of: source)
        }
        return samples.filter { sample in firstAllDay[sample.source].map { sample.timestamp < $0 } ?? true }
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

/// History an importer fetches after its regular sync, one chunk at a time and newest first, recording in its
/// anchor how far back it got, so an interrupted backfill resumes where it stopped. A regular sync without
/// anchor (first or full resync) starts with fresh tokens and so backfills again.
///
/// Nights reach back much further than heart rate: they are cheap (one per day) and carry resting HR and HRV
/// for trends. Trainings first re-read the regular window, so stored ones get facts added in later versions,
/// then go back with the heart rate inside each training.
public struct HistoryBackfill: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case nights
        case trainings
    }

    public let kind: Kind
    let tokenKey: String
    /// Keys of earlier passes. One of them without the current key means an upgrade: the new pass then starts at
    /// yesterday, so the records of the regular window are fetched again too (the regular sync only re-fetches
    /// its last days).
    let legacyTokenKeys: [String]
    let startsWithRegularWindow: Bool

    /// v2: nights gained respiratory rate and SpO₂; v3: naps are kept apart from the night. Each fetches the
    /// history once more.
    public static let nights = HistoryBackfill(kind: .nights, tokenKey: "nightsBackfilledFrom.v3",
                                               legacyTokenKeys: ["nightsBackfilledFrom", "nightsBackfilledFrom.v2"],
                                               startsWithRegularWindow: false)
    /// v2: v1 could run before route access was granted and stored every training without its route.
    public static let trainings = HistoryBackfill(kind: .trainings, tokenKey: "workoutsBackfilledFrom.v2",
                                                  legacyTokenKeys: ["workoutsBackfilledFrom.v1"], startsWithRegularWindow: true)
    public static let all = [nights, trainings]

    /// The next range to fetch, or nil when the history reaches `today − historyDays`.
    public func nextChunk(tokens: [String: Data], today: LocalDate, historyDays: Int, regularHistoryDays: Int,
                          chunkDays: Int) -> ClosedRange<LocalDate>? {
        if rereadsRegularWindow(tokens) { return today.adding(days: -regularHistoryDays)...today }
        let target = today.adding(days: -historyDays)
        let upgraded = legacyTokenKeys.contains { tokens[$0] != nil }
        let start = upgraded ? today.adding(days: -1) : today.adding(days: -regularHistoryDays - 1)
        let end = coveredFrom(tokens).map { $0.adding(days: -1) } ?? start
        guard end >= target else { return nil }
        return max(target, end.adding(days: -(chunkDays - 1)))...end
    }

    /// True while the next chunk is the regular window.
    public func rereadsRegularWindow(_ tokens: [String: Data]) -> Bool {
        startsWithRegularWindow && coveredFrom(tokens) == nil
    }

    public func coveredFrom(_ tokens: [String: Data]) -> LocalDate? {
        tokens[tokenKey].flatMap { LocalDate(isoString: String(decoding: $0, as: UTF8.self)) }
    }

    public func markCovered(_ tokens: inout [String: Data], from day: LocalDate) {
        tokens[tokenKey] = Data(day.description.utf8)
    }

    public static func interval(_ range: ClosedRange<LocalDate>, in timeZone: TimeZone) -> DateInterval {
        DateInterval(start: range.lowerBound.startDate(in: timeZone), end: range.upperBound.adding(days: 1).startDate(in: timeZone))
    }
}

/// An importer that can fetch older nights and trainings after its regular sync.
public protocol HistoryBackfilling: SourceImporter {
    /// One chunk of `backfill` with the anchor advanced past it, or nil when done or before the first sync.
    func backfillChunk(_ backfill: HistoryBackfill, since anchor: SyncAnchor?) async throws -> ImportResult?
}

public struct BackfillStep: Sendable, Hashable {
    /// False when no importer had anything left (or all that did failed).
    public var progressed = false
    public var kind: HistoryBackfill.Kind?
    public var affectedDays: Set<LocalDate> = []
    public var failures: [String: String] = [:]
    /// Oldest day of `kind` covered by the importer that just ran.
    public var reachedBack: LocalDate?

    public init() {}
}
