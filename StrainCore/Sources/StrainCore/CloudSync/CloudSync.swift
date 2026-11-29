import Foundation

/// One page of what changed remotely after a token.
public struct PackageChanges: Sendable {
    public var packages: [EncodedPackage]
    /// Days whose package was removed (the day has nothing left).
    public var deletedDays: [LocalDate]
    public var token: Data?
    /// Another page follows after `token`.
    public var moreComing: Bool

    public init(packages: [EncodedPackage], deletedDays: [LocalDate] = [], token: Data?, moreComing: Bool = false) {
        self.packages = packages
        self.deletedDays = deletedDays
        self.token = token
        self.moreComing = moreComing
    }
}

/// Remote storage for day packages and tracks (CloudKit in the app).
public protocol PackageStore: Sendable {
    func upload(_ packages: [EncodedPackage]) async throws
    /// Removes the packages of days that have nothing left.
    func delete(days: [LocalDate]) async throws
    /// Tracks travel apart from day packages, once per recording; receivers fetch one when it is opened.
    func upload(tracks: [WorkoutTrack]) async throws
    /// Removes the tracks of recordings that went away.
    func delete(tracks: [SourceRef]) async throws
    /// One page of changes after `token`.
    func changes(since token: Data?) async throws -> PackageChanges
}

public struct DayRecords: Sendable {
    public var workouts: [Workout]
    public var nights: [NightlyRecovery]
    public var activities: [DailyActivity]
    public var heartRates: [HeartRateSample]
    public var vitals: [VitalSample]
    public var mindful: [MindfulSession]
    public var daylight: [DaylightSample]

    public init(workouts: [Workout] = [], nights: [NightlyRecovery] = [], activities: [DailyActivity] = [],
                heartRates: [HeartRateSample] = [], vitals: [VitalSample] = [], mindful: [MindfulSession] = [],
                daylight: [DaylightSample] = []) {
        self.workouts = workouts
        self.nights = nights
        self.activities = activities
        self.heartRates = heartRates
        self.vitals = vitals
        self.mindful = mindful
        self.daylight = daylight
    }
}

/// The local side the uploader reads from.
public protocol PackageSourceData: Sendable {
    func dayRecords(for day: LocalDate, timeZone: TimeZone) async throws -> DayRecords
    func dataDays() async throws -> ClosedRange<LocalDate>?
    func uploadedHashes() async throws -> [LocalDate: String]
    func setUploadedHashes(_ hashes: [LocalDate: String]) async throws
    /// Tracks not uploaded yet, newest first.
    func pendingTracks(limit: Int) async throws -> [WorkoutTrack]
    func markTracksUploaded(_ workouts: [SourceRef]) async throws
    /// Uploaded tracks whose recording went away.
    func deletedTracks(limit: Int) async throws -> [SourceRef]
    func markTracksDeleted(_ workouts: [SourceRef]) async throws
}

/// An importer whose changes come in pages, each stored with its anchor before the next is fetched, so ten
/// years of packages never sit in memory at once and an interrupted run continues where it stopped.
public protocol PagedSourceImporter: SourceImporter {
    /// The next page after `anchor`, and whether another follows.
    func nextPage(since anchor: SyncAnchor?) async throws -> (result: ImportResult, moreComing: Bool)
}

/// Receiver side: turns changed packages into import batches. Each package replaces everything the receiver has
/// for that day, so the receiver mirrors the primary device and stays idempotent; a deleted package empties its day.
public struct CloudImporter: PagedSourceImporter {
    public let id = "icloud"
    /// v2: the zone with day packages version 2.
    static let tokenKey = "cloudkit2"
    /// The time zone of each received day, to empty the right span when its package is deleted.
    static let zonesKey = "cloudkit2.zones"

    private let remote: any PackageStore

    public init(remote: any PackageStore) {
        self.remote = remote
    }

    public func nextPage(since anchor: SyncAnchor?) async throws -> (result: ImportResult, moreComing: Bool) {
        var tokens = anchor?.tokens ?? [:]
        var zones = tokens[Self.zonesKey].flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        let changes = try await remote.changes(since: tokens[Self.tokenKey])
        var batch = ImportBatch()
        for package in try changes.packages.map(DayPackageCodec.decode).sorted(by: { $0.day < $1.day }) {
            batch.workouts += package.workouts
            batch.nights += package.nights
            batch.activities += package.activities
            batch.heartRates += try package.unpackedHeartRates
            batch.vitals += package.vitals
            batch.mindful += package.mindful
            batch.daylight += package.daylight
            batch.replacing += Self.everything(in: package.interval)
            zones[package.day.description] = package.timeZoneIdentifier
        }
        for day in changes.deletedDays {
            // A day never received has nothing here to empty.
            guard let zone = zones.removeValue(forKey: day.description).flatMap(TimeZone.init(identifier:)) else { continue }
            batch.replacing += Self.everything(in: day.interval(in: zone))
        }
        tokens[Self.tokenKey] = changes.token
        tokens[Self.zonesKey] = try JSONEncoder().encode(zones)
        return (ImportResult(batch: batch, anchor: SyncAnchor(tokens: tokens, lastSync: .now)), changes.moreComing)
    }

    /// All pages as one result.
    public func importChanges(since anchor: SyncAnchor?) async throws -> ImportResult {
        var merged = ImportResult(batch: ImportBatch(), anchor: anchor ?? SyncAnchor())
        var since = anchor
        while true {
            let (page, moreComing) = try await nextPage(since: since)
            merged.batch.append(page.batch)
            merged.anchor = page.anchor
            guard moreComing else { return merged }
            since = page.anchor
        }
    }

    private static func everything(in interval: DateInterval) -> [ReplaceScope] {
        RecordKind.allCases.map { ReplaceScope(sources: Set(DataSource.allCases), kind: $0, interval: interval) }
    }
}

/// Primary side: rebuilds packages for changed days and for days never uploaded, and uploads only
/// those whose content changed.
public struct PackageUploader: Sendable {
    private let local: any PackageSourceData
    private let remote: any PackageStore
    private let timeZone: TimeZone
    private let batchSize: Int

    public init(local: any PackageSourceData, remote: any PackageStore, timeZone: TimeZone = .current, batchSize: Int = 10) {
        self.local = local
        self.remote = remote
        self.timeZone = timeZone
        self.batchSize = batchSize
    }

    public struct Outcome: Sendable, Hashable {
        public var uploaded: [LocalDate]
        /// Changed days not looked at yet because `limit` was reached; pass them to the next call.
        public var remainingChanged: Set<LocalDate>
        public var isComplete: Bool
        /// Days whose package was built and hashed, uploaded or not.
        public var built = 0
        /// Compressed bytes sent.
        public var uploadedBytes = 0
    }

    @discardableResult
    public func upload(changedDays: Set<LocalDate>, force: Bool = false) async throws -> [LocalDate] {
        try await upload(changedDays: changedDays, force: force, limit: nil).uploaded
    }

    /// Newest days first; with `limit` at most that many packages per call, so a long first upload can be
    /// spread over several calls (and background runs).
    public func upload(changedDays: Set<LocalDate>, force: Bool = false, limit: Int?) async throws -> Outcome {
        let range = try await local.dataDays()
        let known = try await local.uploadedHashes()
        let allDays = range.map { LocalDate.range($0.lowerBound, through: $0.upperBound) } ?? []
        // Outside the range lie days that lost all their data: changed ones, and ones that still have a package.
        let outside = changedDays.union(known.filter { $0.value != Self.emptyHash }.keys).filter { !(range?.contains($0) ?? false) }
        let inside = force ? allDays : allDays.filter { changedDays.contains($0) || known[$0] == nil }
        let candidates = (inside + outside).sorted().reversed()

        var pending: [EncodedPackage] = []
        var emptied: [LocalDate] = []
        var empty: [LocalDate: String] = [:]
        var remaining = changedDays
        var isComplete = true
        var built = 0
        for day in candidates {
            if let limit, pending.count >= limit {
                isComplete = false
                break
            }
            remaining.remove(day)
            built += 1
            let records = try await local.dayRecords(for: day, timeZone: timeZone)
            let package = DayPackage(day: day, timeZone: timeZone, workouts: records.workouts, nights: records.nights,
                                     activities: records.activities, heartRates: records.heartRates, vitals: records.vitals,
                                     mindful: records.mindful, daylight: records.daylight)
            // A day without data gets no package; one that had a package loses it.
            if package.isEmpty {
                if let hash = known[day], hash != Self.emptyHash { emptied.append(day) }
                if known[day] != Self.emptyHash { empty[day] = Self.emptyHash }
                continue
            }
            let encoded = try DayPackageCodec.encode(package)
            if force || known[day] != encoded.hash { pending.append(encoded) }
        }
        if isComplete { remaining = [] }
        if !emptied.isEmpty { try await remote.delete(days: emptied) }
        if !empty.isEmpty { try await local.setUploadedHashes(empty) }

        var uploaded: [LocalDate] = []
        var bytes = 0
        for start in stride(from: 0, to: pending.count, by: batchSize) {
            let chunk = Array(pending[start..<min(start + batchSize, pending.count)])
            try await remote.upload(chunk)
            try await local.setUploadedHashes(Dictionary(uniqueKeysWithValues: chunk.map { ($0.day, $0.hash) }))
            uploaded += chunk.map(\.day)
            bytes += chunk.map(\.payload.count).reduce(0, +)
        }
        return Outcome(uploaded: uploaded, remainingChanged: remaining, isComplete: isComplete, built: built, uploadedBytes: bytes)
    }

    /// Marks a day that has no package, so it isn't built again on every pass.
    public static let emptyHash = "empty"

    /// Removes tracks whose recording went away, then uploads at most `limit` tracks not uploaded yet. Returns how
    /// many went up.
    public func uploadTracks(limit: Int) async throws -> Int {
        let deleted = try await local.deletedTracks(limit: limit)
        if !deleted.isEmpty {
            try await remote.delete(tracks: deleted)
            try await local.markTracksDeleted(deleted)
        }
        let tracks = try await local.pendingTracks(limit: limit)
        guard !tracks.isEmpty else { return 0 }
        try await remote.upload(tracks: tracks)
        try await local.markTracksUploaded(tracks.map(\.workout))
        return tracks.count
    }
}

/// Manual dedup overrides with a stable identity, so devices can merge their logs.
public struct LoggedOverride: Codable, Hashable, Sendable {
    public var id: String
    public var createdAt: Date
    public var override: DedupOverride

    public init(id: String, createdAt: Date, override: DedupOverride) {
        self.id = id
        self.createdAt = createdAt
        self.override = override
    }
}

public enum OverrideLog {
    /// Union by id, ordered by creation time, then id: every device replays the same sequence.
    public static func merge(_ lhs: [LoggedOverride], _ rhs: [LoggedOverride]) -> [LoggedOverride] {
        var byID: [String: LoggedOverride] = [:]
        for entry in lhs + rhs where byID[entry.id] == nil {
            byID[entry.id] = entry
        }
        return byID.values.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }
}
