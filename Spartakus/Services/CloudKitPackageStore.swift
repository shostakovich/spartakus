import CloudKit
import Foundation
import StrainCore

/// Day packages in the private CloudKit database, one record per day in a custom zone so changes can be
/// fetched incrementally with a server change token.
actor CloudKitPackageStore: PackageStore {
    static let containerID = "iCloud.de.rocu.spartakus"

    private let database = CKContainer(identifier: containerID).privateCloudDatabase
    private let zoneID = CKRecordZone.ID(zoneName: "Spartakus", ownerName: CKCurrentUserDefaultName)
    private var zoneReady = false

    func upload(_ packages: [EncodedPackage]) async throws {
        guard !packages.isEmpty else { return }
        try await ensureZone()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let records = try packages.map { package in
            let file = folder.appendingPathComponent("\(package.day).pkg")
            try package.payload.write(to: file)
            let record = CKRecord(recordType: "DayPackage", recordID: CKRecord.ID(recordName: package.day.description, zoneID: zoneID))
            record["day"] = package.day.description
            record["version"] = package.version
            record["contentHash"] = package.hash
            record["payload"] = CKAsset(fileURL: file)
            return record
        }
        let result = try await database.modifyRecords(saving: records, deleting: [], savePolicy: .allKeys, atomically: false)
        for (_, saved) in result.saveResults { _ = try saved.get() }
    }

    func changes(since token: Data?) async throws -> PackageChanges {
        try await ensureZone()
        do {
            return try await fetchChanges(since: token.flatMap(Self.unarchive))
        } catch let error as CKError where error.code == .changeTokenExpired {
            return try await fetchChanges(since: nil)
        }
    }

    private func fetchChanges(since start: CKServerChangeToken?) async throws -> PackageChanges {
        var token = start
        var packages: [String: EncodedPackage] = [:]
        var moreComing = true
        while moreComing {
            let result = try await database.recordZoneChanges(inZoneWith: zoneID, since: token)
            for (_, modification) in result.modificationResultsByID {
                if let package = try Self.package(from: modification.get().record) {
                    packages[package.day.description] = package
                }
            }
            token = result.changeToken
            moreComing = result.moreComing
        }
        let archived = try token.map { try NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        return PackageChanges(packages: packages.values.sorted { $0.day < $1.day }, token: archived)
    }

    private static func package(from record: CKRecord) throws -> EncodedPackage? {
        guard let dayString = record["day"] as? String, let day = LocalDate(isoString: dayString),
              let asset = record["payload"] as? CKAsset, let url = asset.fileURL else { return nil }
        return EncodedPackage(day: day, version: record["version"] as? Int ?? 1,
                              hash: record["contentHash"] as? String ?? "", payload: try Data(contentsOf: url))
    }

    private static func unarchive(_ data: Data) -> CKServerChangeToken? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
    }

    /// Silent push to this device whenever another device saves a package, so receivers (Mac, iPad)
    /// fetch in the background. Saved once per device; saving it again is harmless.
    func subscribeToChanges() async throws {
        let id = "day-packages"
        guard !UserDefaults.standard.bool(forKey: "cloudSubscription.\(id)") else { return }
        try await ensureZone()
        let subscription = CKRecordZoneSubscription(zoneID: zoneID, subscriptionID: id)
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info
        _ = try await database.modifySubscriptions(saving: [subscription], deleting: [])
        UserDefaults.standard.set(true, forKey: "cloudSubscription.\(id)")
    }

    private func ensureZone() async throws {
        guard !zoneReady else { return }
        _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: [])
        zoneReady = true
    }
}
