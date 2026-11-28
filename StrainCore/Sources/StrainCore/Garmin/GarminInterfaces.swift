import Foundation

// Phase 2: Garmin Connect personal API. Only the contract and the mapping exist so far;
// a concrete `GarminConnectClient` and `FITDecoding` implementation plug in here.

public struct GarminActivitySummary: Codable, Sendable, Hashable {
    public var activityId: Int64
    public var activityTypeKey: String
    public var startTimeGMT: Date
    public var durationSeconds: Double
    public var timeZoneIdentifier: String?
    public var calories: Double?
    public var distanceMeters: Double?

    public init(activityId: Int64, activityTypeKey: String, startTimeGMT: Date, durationSeconds: Double,
                timeZoneIdentifier: String? = nil, calories: Double? = nil, distanceMeters: Double? = nil) {
        self.activityId = activityId
        self.activityTypeKey = activityTypeKey
        self.startTimeGMT = startTimeGMT
        self.durationSeconds = durationSeconds
        self.timeZoneIdentifier = timeZoneIdentifier
        self.calories = calories
        self.distanceMeters = distanceMeters
    }
}

public struct FITHeartRateRecord: Sendable, Hashable {
    public var timestamp: Date
    public var bpm: Double

    public init(timestamp: Date, bpm: Double) {
        self.timestamp = timestamp
        self.bpm = bpm
    }
}

public protocol GarminConnectClient: Sendable {
    func activities(since: Date) async throws -> [GarminActivitySummary]
    func fitFile(activityID: Int64) async throws -> Data
}

public protocol FITDecoding: Sendable {
    func heartRateRecords(from fit: Data) throws -> [FITHeartRateRecord]
}

public struct GarminImporter: SourceImporter {
    public let id = "garmin"

    private let client: any GarminConnectClient
    private let decoder: any FITDecoding
    private let initialHistoryDays: Int
    private let now: @Sendable () -> Date

    public init(client: any GarminConnectClient, decoder: any FITDecoding, initialHistoryDays: Int = 120,
                now: @escaping @Sendable () -> Date = Date.init) {
        self.client = client
        self.decoder = decoder
        self.initialHistoryDays = initialHistoryDays
        self.now = now
    }

    public func importChanges(since anchor: SyncAnchor?) async throws -> ImportResult {
        let syncTime = now()
        let since = anchor?.lastSync?.addingTimeInterval(-86_400) ?? syncTime.addingTimeInterval(-Double(initialHistoryDays) * 86_400)
        var batch = ImportBatch()
        for activity in try await client.activities(since: since) {
            let ref = SourceRef(source: .garminAPI, recordID: String(activity.activityId))
            batch.workouts.append(Workout(
                ref: ref, activityName: activity.activityTypeKey, activityType: .fromName(activity.activityTypeKey),
                start: activity.startTimeGMT, end: activity.startTimeGMT.addingTimeInterval(activity.durationSeconds),
                timeZoneIdentifier: activity.timeZoneIdentifier, energyKcal: activity.calories,
                distanceMeters: activity.distanceMeters, isIndoor: ActivityType.isIndoorName(activity.activityTypeKey),
                sourceBundleID: "com.garmin.connect.api"
            ))
            let records = try decoder.heartRateRecords(from: try await client.fitFile(activityID: activity.activityId))
            batch.heartRates += records.map {
                HeartRateSample(
                    ref: SourceRef(source: .garminAPI, recordID: "\(activity.activityId)-\(Int($0.timestamp.timeIntervalSince1970))"),
                    timestamp: $0.timestamp, bpm: $0.bpm, context: .workout, sourceBundleID: "com.garmin.connect.api"
                )
            }
        }
        return ImportResult(batch: batch, anchor: SyncAnchor(lastSync: syncTime))
    }
}
