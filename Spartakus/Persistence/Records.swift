import Foundation
import SwiftData
import StrainCore

@Model
final class WorkoutRecord {
    #Index<WorkoutRecord>([\.start], [\.sourceRaw])
    @Attribute(.unique) var key: String
    var sourceRaw: String
    var recordID: String
    var activityName: String
    var categoryRaw: String
    var start: Date
    var end: Date
    var timeZoneIdentifier: String?
    var energyKcal: Double?
    var distanceMeters: Double?
    var sourceBundleID: String?

    init(_ workout: Workout) {
        key = workout.ref.description
        sourceRaw = workout.ref.source.rawValue
        recordID = workout.ref.recordID
        activityName = workout.activityName
        categoryRaw = workout.category.rawValue
        start = workout.start
        end = workout.end
        timeZoneIdentifier = workout.timeZoneIdentifier
        energyKcal = workout.energyKcal
        distanceMeters = workout.distanceMeters
        sourceBundleID = workout.sourceBundleID
    }

    var workout: Workout? {
        guard let source = DataSource(rawValue: sourceRaw) else { return nil }
        return Workout(
            ref: SourceRef(source: source, recordID: recordID), activityName: activityName,
            category: ActivityCategory(rawValue: categoryRaw), start: start, end: end,
            timeZoneIdentifier: timeZoneIdentifier, energyKcal: energyKcal, distanceMeters: distanceMeters,
            sourceBundleID: sourceBundleID
        )
    }
}

@Model
final class HeartRateRecord {
    #Index<HeartRateRecord>([\.timestamp], [\.sourceRaw, \.timestamp])
    @Attribute(.unique) var key: String
    var sourceRaw: String
    var recordID: String
    var timestamp: Date
    var bpm: Double
    var contextRaw: String
    var sourceBundleID: String?

    init(_ sample: HeartRateSample) {
        key = sample.ref.description
        sourceRaw = sample.ref.source.rawValue
        recordID = sample.ref.recordID
        timestamp = sample.timestamp
        bpm = sample.bpm
        contextRaw = sample.context.rawValue
        sourceBundleID = sample.sourceBundleID
    }

    var sample: HeartRateSample? {
        guard let source = DataSource(rawValue: sourceRaw) else { return nil }
        return HeartRateSample(
            ref: SourceRef(source: source, recordID: recordID), timestamp: timestamp, bpm: bpm,
            context: HeartRateContext(rawValue: contextRaw) ?? .allDay, sourceBundleID: sourceBundleID
        )
    }
}

@Model
final class NightRecord {
    #Index<NightRecord>([\.night], [\.sleepEnd])
    @Attribute(.unique) var key: String
    var sourceRaw: String
    var recordID: String
    var night: String
    var sleepEnd: Date
    var payload: Data

    init(_ recovery: NightlyRecovery) throws {
        key = recovery.ref.description
        sourceRaw = recovery.ref.source.rawValue
        recordID = recovery.ref.recordID
        night = recovery.night.description
        sleepEnd = recovery.sleepEnd
        payload = try JSONEncoder().encode(recovery)
    }

    var recovery: NightlyRecovery? { try? JSONDecoder().decode(NightlyRecovery.self, from: payload) }
}

@Model
final class ActivityRecord {
    @Attribute(.unique) var key: String
    var sourceRaw: String
    var recordID: String
    var day: String
    var dayStart: Date
    var activeEnergyKcal: Double?
    var steps: Int?

    init(_ activity: DailyActivity, timeZone: TimeZone) {
        key = activity.ref.description
        sourceRaw = activity.ref.source.rawValue
        recordID = activity.ref.recordID
        day = activity.day.description
        dayStart = activity.day.startDate(in: timeZone)
        activeEnergyKcal = activity.activeEnergyKcal
        steps = activity.steps
    }

    var activity: DailyActivity? {
        guard let source = DataSource(rawValue: sourceRaw), let localDay = LocalDate(isoString: day) else { return nil }
        return DailyActivity(ref: SourceRef(source: source, recordID: recordID), day: localDay, activeEnergyKcal: activeEnergyKcal, steps: steps)
    }
}

@Model
final class OverrideRecord {
    var sequence: Int
    var createdAt: Date
    var payload: Data
    /// Stable identity for merging logs across devices; nil for records created before iCloud sync.
    var uuid: String?

    init(sequence: Int, override: DedupOverride) throws {
        self.sequence = sequence
        createdAt = .now
        payload = try JSONEncoder().encode(override)
        uuid = UUID().uuidString
    }

    init(_ logged: LoggedOverride) throws {
        sequence = 0
        createdAt = logged.createdAt
        payload = try JSONEncoder().encode(logged.override)
        uuid = logged.id
    }

    var override: DedupOverride? { try? JSONDecoder().decode(DedupOverride.self, from: payload) }

    var logged: LoggedOverride? {
        guard let uuid, let override else { return nil }
        return LoggedOverride(id: uuid, createdAt: createdAt, override: override)
    }
}

@Model
final class UploadedPackageRecord {
    @Attribute(.unique) var day: String
    var contentHash: String

    init(day: LocalDate, contentHash: String) {
        self.day = day.description
        self.contentHash = contentHash
    }
}

@Model
final class AnchorRecord {
    @Attribute(.unique) var importerID: String
    var payload: Data

    init(importerID: String, anchor: SyncAnchor) throws {
        self.importerID = importerID
        payload = try JSONEncoder().encode(anchor)
    }
}

@Model
final class DailyLoadRecord {
    @Attribute(.unique) var day: String
    var trimp: Double
    var strain: Double

    init(day: LocalDate, trimp: Double, strain: Double) {
        self.day = day.description
        self.trimp = trimp
        self.strain = strain
    }
}

enum PersistenceModels {
    static let models: [any PersistentModel.Type] = [
        WorkoutRecord.self, HeartRateRecord.self, NightRecord.self, ActivityRecord.self,
        OverrideRecord.self, AnchorRecord.self, DailyLoadRecord.self, UploadedPackageRecord.self,
    ]
}
