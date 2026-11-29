import CloudKit
import Foundation
import SpartakusCore

/// Day packages and tracks in the private CloudKit database, in a custom zone so changes can be fetched
/// incrementally with a server change token.
///
/// Zone `Spartakus2` holds day packages version 2 (every heart-rate sample) and one `Track` record per recording.
/// The old zone `Spartakus` (version 1) gets a marker package of version 2, so an older app on another device
/// says "newer version" instead of silently going stale.
actor CloudKitPackageStore: PackageStore {
    static let containerID = "iCloud.de.rocu.spartakus"
    private static let subscriptionID = "day-packages-2"
    /// Fields a receiver fetches with changes: a track's points stay on the server until the training is opened.
    private static let changeKeys: [CKRecord.FieldKey] = ["day", "version", "contentHash", "payload"]
    /// Packages per page; with their assets a page stays a few megabytes.
    private static let pageSize = 50

    private let database = CKContainer(identifier: containerID).privateCloudDatabase
    private let zoneID = CKRecordZone.ID(zoneName: "Spartakus2", ownerName: CKCurrentUserDefaultName)
    private let oldZoneID = CKRecordZone.ID(zoneName: "Spartakus", ownerName: CKCurrentUserDefaultName)

    /// Kept across launches, so a background wake does not create the zone again each time.
    private var zoneReady: Bool {
        get { UserDefaults.standard.bool(forKey: "cloudZoneReady.\(zoneID.zoneName)") }
        set { UserDefaults.standard.set(newValue, forKey: "cloudZoneReady.\(zoneID.zoneName)") }
    }

    // MARK: Upload

    func upload(_ packages: [EncodedPackage]) async throws {
        guard !packages.isEmpty else { return }
        try await inZone {
            try await self.save(packages.map { package in
                (CKRecord.ID(recordName: package.day.description, zoneID: self.zoneID), "DayPackage", package.payload, [
                    "day": package.day.description as NSString, "version": package.version as NSNumber, "contentHash": package.hash as NSString,
                ])
            }, assetKey: "payload")
        }
    }

    func delete(days: [LocalDate]) async throws {
        try await delete(names: days.map(\.description))
    }

    func delete(tracks: [SourceRef]) async throws {
        try await delete(names: tracks.map(\.description))
    }

    private func delete(names: [String]) async throws {
        guard !names.isEmpty else { return }
        try await inZone {
            let ids = names.map { CKRecord.ID(recordName: $0, zoneID: self.zoneID) }
            let result = try await self.database.modifyRecords(saving: [], deleting: ids, savePolicy: .allKeys, atomically: false)
            for (_, deleted) in result.deleteResults {
                do { try deleted.get() } catch let error as CKError where error.code == .unknownItem {}
            }
        }
    }

    func upload(tracks: [WorkoutTrack]) async throws {
        guard !tracks.isEmpty else { return }
        let records = try tracks.map { track in
            (CKRecord.ID(recordName: track.workout.description, zoneID: zoneID), "Track", try track.encoded(), [
                "workout": track.workout.description as NSString,
                "start": (track.points.first?.time ?? .distantPast) as NSDate,
            ] as [String: any CKRecordValueProtocol])
        }
        try await inZone { try await self.save(records, assetKey: "points") }
    }

    /// Saves records whose payload goes into an asset, written to temporary files for the upload.
    private func save(_ records: [(id: CKRecord.ID, type: String, payload: Data, fields: [String: any CKRecordValueProtocol])], assetKey: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ckRecords = try records.enumerated().map { index, entry in
            let file = folder.appendingPathComponent("\(index).bin")
            try entry.payload.write(to: file)
            let record = CKRecord(recordType: entry.type, recordID: entry.id)
            for (key, value) in entry.fields { record[key] = value }
            record[assetKey] = CKAsset(fileURL: file)
            return record
        }
        let result = try await database.modifyRecords(saving: ckRecords, deleting: [], savePolicy: .allKeys, atomically: false)
        for (_, saved) in result.saveResults { _ = try saved.get() }
    }

    // MARK: Changes

    func changes(since token: Data?) async throws -> PackageChanges {
        try await inZone {
            do {
                return try await self.page(since: token.flatMap(Self.unarchive))
            } catch let error as CKError where error.code == .changeTokenExpired {
                return try await self.page(since: nil)
            }
        }
    }

    private func page(since start: CKServerChangeToken?) async throws -> PackageChanges {
        let result = try await database.recordZoneChanges(inZoneWith: zoneID, since: start, desiredKeys: Self.changeKeys, resultsLimit: Self.pageSize)
        var packages: [String: EncodedPackage] = [:]
        for (_, modification) in result.modificationResultsByID {
            // Tracks come without their points (`changeKeys`) and are fetched when opened.
            if let package = try Self.package(from: modification.get().record) {
                packages[package.day.description] = package
            }
        }
        let deletedDays = result.deletions.filter { $0.recordType == "DayPackage" }.compactMap { LocalDate(isoString: $0.recordID.recordName) }
        let token = try NSKeyedArchiver.archivedData(withRootObject: result.changeToken, requiringSecureCoding: true)
        return PackageChanges(packages: packages.values.sorted { $0.day < $1.day }, deletedDays: deletedDays, token: token,
                              moreComing: result.moreComing)
    }

    private static func package(from record: CKRecord) throws -> EncodedPackage? {
        guard record.recordType == "DayPackage", let dayString = record["day"] as? String, let day = LocalDate(isoString: dayString),
              let asset = record["payload"] as? CKAsset, let url = asset.fileURL else { return nil }
        return EncodedPackage(day: day, version: record["version"] as? Int ?? 1,
                              hash: record["contentHash"] as? String ?? "", payload: try Data(contentsOf: url))
    }

    private static func unarchive(_ data: Data) -> CKServerChangeToken? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
    }

    // MARK: Tracks on receivers

    /// The track of a recording, fetched when its training is opened; nil when the source uploaded none.
    func track(of workout: SourceRef) async throws -> WorkoutTrack? {
        do {
            let record = try await database.record(for: CKRecord.ID(recordName: workout.description, zoneID: zoneID))
            guard let asset = record["points"] as? CKAsset, let url = asset.fileURL else { return nil }
            return try WorkoutTrack(workout: workout, encoded: Data(contentsOf: url))
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            return nil
        }
    }

    // MARK: Zones

    /// Silent push to this device whenever another device saves a package, so receivers (Mac, iPad)
    /// fetch in the background. Saved once per device; saving it again is harmless.
    func subscribeToChanges() async throws {
        guard !UserDefaults.standard.bool(forKey: "cloudSubscription.\(Self.subscriptionID)") else { return }
        try await ensureZone()
        let subscription = CKRecordZoneSubscription(zoneID: zoneID, subscriptionID: Self.subscriptionID)
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info
        _ = try await database.modifySubscriptions(saving: [subscription], deleting: [])
        UserDefaults.standard.set(true, forKey: "cloudSubscription.\(Self.subscriptionID)")
    }

    /// Once, from the source device: a package of version 2 in the old zone makes an older app on a receiver say
    /// "newer version" (it refuses the package without moving its token) instead of going stale without a word.
    func markOldZone() async throws {
        let key = "cloudOldZoneMarked"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: oldZoneID)], deleting: [])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("marker.bin")
        try Data().write(to: file)
        let record = CKRecord(recordType: "DayPackage", recordID: CKRecord.ID(recordName: "version-2", zoneID: oldZoneID))
        record["day"] = "1970-01-01"
        record["version"] = DayPackage.currentVersion
        record["contentHash"] = "version-2"
        record["payload"] = CKAsset(fileURL: file)
        _ = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys, atomically: false)
        UserDefaults.standard.set(true, forKey: key)
    }

    /// Runs `operation` once the zone exists. A zone the user deleted (or that a reset removed) is created again
    /// and the operation tried once more.
    private func inZone<T: Sendable>(_ operation: () async throws -> T) async throws -> T {
        try await ensureZone()
        do {
            return try await operation()
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            zoneReady = false
            try await ensureZone()
            return try await operation()
        }
    }

    private func ensureZone() async throws {
        guard !zoneReady else { return }
        _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: [])
        zoneReady = true
    }
}
