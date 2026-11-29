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
    /// GPS tracks of recordings, stored with them and replaced as a whole.
    public var tracks: [WorkoutTrack]
    public var deleted: [Deletion]
    public var replacing: [ReplaceScope]

    public init(workouts: [Workout] = [], heartRates: [HeartRateSample] = [], nights: [NightlyRecovery] = [],
                activities: [DailyActivity] = [], vitals: [VitalSample] = [], mindful: [MindfulSession] = [],
                daylight: [DaylightSample] = [], tracks: [WorkoutTrack] = [], deleted: [Deletion] = [], replacing: [ReplaceScope] = []) {
        self.tracks = tracks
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
    /// and don't change exertion or load, so they only matter for day packages (and values derived on read).
    public var vitalDays: Set<LocalDate> { Set(vitals.map(\.day) + mindful.map(\.day) + daylight.map(\.day)) }

    /// `includingReplaced`: every day of a replace scope counts, whether or not its records changed.
    public func affectedDays(in timeZone: TimeZone, includingReplaced: Bool = true) -> Set<LocalDate> {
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
        if includingReplaced { replacing.forEach { add($0.interval) } }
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
    /// Records of `kind` from `sources` inside `interval` as stored (only that kind's list is filled), so a sync
    /// can tell which days an import really changes. Workouts by start, heart rate by timestamp, nights by
    /// wake-up, the rest by their day's start or their own start.
    func stored(_ kind: RecordKind, sources: Set<DataSource>, in interval: DateInterval) async throws -> ImportBatch
    /// Records of `kind` stored under these keys, wherever they lie (only that kind's list is filled). Not for heart
    /// rate, whose identity includes its time.
    func stored(_ kind: RecordKind, keys: [SourceRef]) async throws -> ImportBatch
    /// Applies replace scopes, deletions and upserts atomically, then saves the anchor.
    /// Returns days touched by deleted records.
    func apply(_ batch: ImportBatch, anchor: SyncAnchor, importerID: String) async throws -> Set<LocalDate>
}

public struct SyncReport: Sendable, Hashable {
    public var recordCounts: [String: Int] = [:]
    /// Deletions the source reported, per importer (HealthKit only knows the UUID).
    public var deletionCounts: [String: Int] = [:]
    /// Seconds per importer reading its source, and storing what it read.
    public var importSeconds: [String: Double] = [:]
    public var storeSeconds: [String: Double] = [:]
    public var failures: [String: Problem] = [:]
    public var affectedDays: Set<LocalDate> = []
    /// Days with changed vitals only (see `ImportBatch.vitalDays`).
    public var vitalDays: Set<LocalDate> = []
    /// Workouts that are new or differ from what was stored: a wake about a workout that brought none isn't urgent.
    public var changedWorkouts = 0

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
                    // Only workout heart rate of old trainings: the heart rate pass replaces its chunk, and dropping
                    // its samples there would delete what is stored.
                    if backfill.kind == .trainings {
                        result.batch.heartRates = try await withoutAllDayOverlap(result.batch.heartRates)
                    }
                    let deletedDays = try await store.apply(result.batch, anchor: result.anchor, importerID: importer.id)
                    step.progressed = true
                    step.kind = backfill.kind
                    step.affectedDays = result.batch.affectedDays(in: timeZone).union(deletedDays)
                    step.reachedBack = backfill.coveredFrom(result.anchor.tokens)
                    return step
                } catch {
                    step.failures[importer.id] = Problem(error)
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
        let clock = ContinuousClock()
        for importer in importers {
            do {
                let anchor = fullResync ? nil : try await store.anchor(for: importer.id)
                let readStart = clock.now
                if let paged = importer as? any PagedSourceImporter {
                    var since = anchor
                    while true {
                        let pageStart = clock.now
                        let page = try await paged.nextPage(since: since)
                        report.importSeconds[importer.id, default: 0] += Self.seconds(clock.now - pageStart)
                        try await apply(page.result, of: importer.id, to: &report, clock: clock)
                        guard page.moreComing else { break }
                        since = page.result.anchor
                    }
                } else {
                    let result = try await importer.importChanges(since: anchor)
                    report.importSeconds[importer.id] = Self.seconds(clock.now - readStart)
                    try await apply(result, of: importer.id, to: &report, clock: clock)
                }
            } catch {
                report.failures[importer.id] = Problem(error)
            }
        }
        return report
    }

    private func apply(_ result: ImportResult, of importerID: String, to report: inout SyncReport, clock: ContinuousClock) async throws {
        let storeStart = clock.now
        let (changed, previous) = try await changes(in: result.batch)
        let deletedDays = try await store.apply(result.batch, anchor: result.anchor, importerID: importerID)
        report.storeSeconds[importerID, default: 0] += Self.seconds(clock.now - storeStart)
        report.recordCounts[importerID, default: 0] += result.batch.recordCount
        report.deletionCounts[importerID, default: 0] += result.batch.deleted.count
        // Records the source delivered again unchanged (window syncs, re-read workouts) touch no day;
        // records the window no longer has come back from `apply` as deleted days.
        report.affectedDays.formUnion(changed.affectedDays(in: timeZone, includingReplaced: false))
        // A record that keeps its key but moves (a revised sleep) leaves its old day too.
        report.affectedDays.formUnion(previous.affectedDays(in: timeZone, includingReplaced: false))
        report.affectedDays.formUnion(deletedDays)
        report.vitalDays.formUnion(changed.vitalDays.union(previous.vitalDays))
        report.changedWorkouts += changed.workouts.count
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    /// Above this many records of one kind (a first import, a full resync) they are all taken as changed: comparing
    /// would cost more than recomputing.
    static let comparedRecordLimit = 20_000

    /// The records of `batch` that are new or differ from what is stored under the same key (`changed`), and the
    /// stored versions of those that differ (`previous`, for the days they leave). Replace scopes and deletions are
    /// left out; `apply` reports the days they touch.
    func changes(in batch: ImportBatch) async throws -> (changed: ImportBatch, previous: ImportBatch) {
        var changed = ImportBatch(), previous = ImportBatch()
        (changed.workouts, previous.workouts) = try await differing(batch.workouts, .workout, key: \.ref, time: \.start)
        (changed.heartRates, previous.heartRates) = try await differing(batch.heartRates, .heartRate, key: \.ref, time: \.timestamp)
        (changed.nights, previous.nights) = try await differing(batch.nights, .night, key: \.ref, time: \.sleepEnd)
        (changed.activities, previous.activities) = try await differing(batch.activities, .activity, key: \.ref,
                                                                        time: { $0.day.startDate(in: self.timeZone) })
        (changed.vitals, previous.vitals) = try await differing(batch.vitals, .vital, key: \.ref, time: \.date)
        (changed.mindful, previous.mindful) = try await differing(batch.mindful, .mindful, key: \.ref, time: \.start)
        (changed.daylight, previous.daylight) = try await differing(batch.daylight, .daylight, key: \.ref, time: \.start)
        return (changed, previous)
    }

    private func differing<Record: Hashable & Sendable>(_ records: [Record], _ kind: RecordKind, key: (Record) -> SourceRef,
                                                       time: (Record) -> Date) async throws -> (changed: [Record], previous: [Record]) {
        guard !records.isEmpty, records.count <= Self.comparedRecordLimit else { return (records, []) }
        var stored: [Record] = []
        if kind == .heartRate {
            // Only the stretches the batch covers: a page with today and a day years back must not read the years between.
            let sources = Set(records.map { key($0).source })
            for span in Self.spans(records.map(time)) {
                stored += try await store.stored(kind, sources: sources, in: span).records(of: kind).compactMap { $0 as? Record }
            }
        } else {
            // By key: a record that moved to another day is found where it was.
            stored = try await store.stored(kind, keys: records.map(key)).records(of: kind).compactMap { $0 as? Record }
        }
        let storedByKey = Dictionary(stored.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
        let changed = records.filter { storedByKey[key($0)] != $0 }
        return (changed, changed.compactMap { storedByKey[key($0)] })
    }

    /// The times as intervals that break wherever a day passes without one.
    static func spans(_ times: [Date]) -> [DateInterval] {
        var spans: [DateInterval] = []
        for time in times.sorted() {
            if let last = spans.last, time.timeIntervalSince(last.end) <= 86_400 {
                spans[spans.count - 1] = DateInterval(start: last.start, end: max(last.end, time.addingTimeInterval(1)))
            } else {
                spans.append(DateInterval(start: time, end: time.addingTimeInterval(1)))
            }
        }
        return spans
    }
}

extension ImportBatch {
    /// Adds the records, deletions and replace scopes of `other`.
    public mutating func append(_ other: ImportBatch) {
        workouts += other.workouts
        heartRates += other.heartRates
        nights += other.nights
        activities += other.activities
        vitals += other.vitals
        mindful += other.mindful
        daylight += other.daylight
        tracks += other.tracks
        deleted += other.deleted
        replacing += other.replacing
    }

    /// The list of `kind`, type-erased.
    func records(of kind: RecordKind) -> [any Sendable] {
        switch kind {
        case .workout: workouts
        case .heartRate: heartRates
        case .night: nights
        case .activity: activities
        case .vital: vitals
        case .mindful: mindful
        case .daylight: daylight
        }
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
        /// All-day heart rate older than the regular window.
        case heartRate
    }

    public let kind: Kind
    let tokenKey: String
    /// Keys of earlier passes. One of them without the current key means an upgrade: the new pass then starts at
    /// yesterday, so the records of the regular window are fetched again too (the regular sync only re-fetches
    /// its last days).
    let legacyTokenKeys: [String]
    let startsWithRegularWindow: Bool
    /// Stops this many days back even when the history goes further; a later pass with the same token continues.
    var reachesBackDays: Int?

    /// v2: nights gained respiratory rate and SpO₂; v3: naps are kept apart from the night. Each fetches the
    /// history once more.
    public static let nights = HistoryBackfill(kind: .nights, tokenKey: "nightsBackfilledFrom.v3",
                                               legacyTokenKeys: ["nightsBackfilledFrom", "nightsBackfilledFrom.v2"],
                                               startsWithRegularWindow: false)
    /// v2: v1 could run before route access was granted and stored every training without its route.
    /// v3: heart rate inside old trainings at the source's own resolution instead of minutes, and their tracks.
    public static let trainings = HistoryBackfill(kind: .trainings, tokenKey: "workoutsBackfilledFrom.v3",
                                                  legacyTokenKeys: ["workoutsBackfilledFrom.v1", "workoutsBackfilledFrom.v2"],
                                                  startsWithRegularWindow: true)
    /// All-day heart rate as far back as the nights, newest first, after the trainings (the biggest pass).
    public static let heartRate = HistoryBackfill(kind: .heartRate, tokenKey: "heartRateBackfilledFrom.v1", legacyTokenKeys: [],
                                                  startsWithRegularWindow: false)
    /// The same pass up to the regular window of 120 days, before everything else: training load and the baselines
    /// need it, and a first sync reads only two weeks of heart rate.
    public static let recentHeartRate = HistoryBackfill(kind: .heartRate, tokenKey: "heartRateBackfilledFrom.v1", legacyTokenKeys: [],
                                                        startsWithRegularWindow: false, reachesBackDays: 120)
    public static let all = [recentHeartRate, nights, trainings, heartRate]

    /// Changes whenever a pass is added or fetched again, so a history marked complete under an older set of passes
    /// counts as pending.
    public static var version: String { all.map(\.tokenKey).joined(separator: ",") }

    /// The next range to fetch, or nil when the history reaches `today − historyDays`.
    public func nextChunk(tokens: [String: Data], today: LocalDate, historyDays: Int, regularHistoryDays: Int,
                          chunkDays: Int) -> ClosedRange<LocalDate>? {
        if rereadsRegularWindow(tokens) { return today.adding(days: -regularHistoryDays)...today }
        let target = today.adding(days: -min(historyDays, reachesBackDays ?? historyDays))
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
    public var failures: [String: Problem] = [:]
    /// Oldest day of `kind` covered by the importer that just ran.
    public var reachedBack: LocalDate?

    public init() {}
}
