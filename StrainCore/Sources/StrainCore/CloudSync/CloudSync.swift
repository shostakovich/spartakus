import Foundation

public struct PackageChanges: Sendable {
    public var packages: [EncodedPackage]
    public var token: Data?

    public init(packages: [EncodedPackage], token: Data?) {
        self.packages = packages
        self.token = token
    }
}

/// Remote storage for day packages (CloudKit in the app).
public protocol PackageStore: Sendable {
    func upload(_ packages: [EncodedPackage]) async throws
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
}

/// Receiver side: turns changed packages into an import batch. Each package replaces everything the
/// receiver has for that day, so the receiver mirrors the primary device and stays idempotent.
public struct CloudImporter: SourceImporter {
    public let id = "icloud"
    static let tokenKey = "cloudkit"

    private let remote: any PackageStore

    public init(remote: any PackageStore) {
        self.remote = remote
    }

    public func importChanges(since anchor: SyncAnchor?) async throws -> ImportResult {
        let changes = try await remote.changes(since: anchor?.tokens[Self.tokenKey])
        var batch = ImportBatch()
        let packages = try changes.packages.map(DayPackageCodec.decode).sorted { $0.day < $1.day }
        for package in packages {
            batch.workouts += package.workouts
            batch.nights += package.nights
            batch.activities += package.activities
            batch.heartRates += package.unpackedHeartRates
            batch.vitals += package.vitals
            batch.mindful += package.mindful
            batch.daylight += package.daylight
            batch.replacing += RecordKind.allCases.map {
                ReplaceScope(sources: Set(DataSource.allCases), kind: $0, interval: package.interval)
            }
        }
        var tokens = anchor?.tokens ?? [:]
        tokens[Self.tokenKey] = changes.token
        return ImportResult(batch: batch, anchor: SyncAnchor(tokens: tokens, lastSync: .now))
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
    }

    @discardableResult
    public func upload(changedDays: Set<LocalDate>, force: Bool = false) async throws -> [LocalDate] {
        try await upload(changedDays: changedDays, force: force, limit: nil).uploaded
    }

    /// Newest days first; with `limit` at most that many packages per call, so a long first upload can be
    /// spread over several calls (and background runs).
    public func upload(changedDays: Set<LocalDate>, force: Bool = false, limit: Int?) async throws -> Outcome {
        guard let range = try await local.dataDays() else { return Outcome(uploaded: [], remainingChanged: [], isComplete: true) }
        let known = try await local.uploadedHashes()
        let allDays = LocalDate.range(range.lowerBound, through: range.upperBound)
        let candidates = (force ? allDays : allDays.filter { changedDays.contains($0) || known[$0] == nil }).reversed()

        var pending: [EncodedPackage] = []
        var remaining = changedDays
        var isComplete = true
        for day in candidates {
            if let limit, pending.count >= limit {
                isComplete = false
                break
            }
            remaining.remove(day)
            let records = try await local.dayRecords(for: day, timeZone: timeZone)
            let package = DayPackage(day: day, timeZone: timeZone, workouts: records.workouts, nights: records.nights,
                                     activities: records.activities, heartRates: records.heartRates, vitals: records.vitals,
                                     mindful: records.mindful, daylight: records.daylight)
            let encoded = try DayPackageCodec.encode(package)
            if force || known[day] != encoded.hash { pending.append(encoded) }
        }
        if isComplete { remaining = [] }

        var uploaded: [LocalDate] = []
        for start in stride(from: 0, to: pending.count, by: batchSize) {
            let chunk = Array(pending[start..<min(start + batchSize, pending.count)])
            try await remote.upload(chunk)
            try await local.setUploadedHashes(Dictionary(uniqueKeysWithValues: chunk.map { ($0.day, $0.hash) }))
            uploaded += chunk.map(\.day)
        }
        return Outcome(uploaded: uploaded, remainingChanged: remaining, isComplete: isComplete)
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
