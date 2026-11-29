import Foundation
import SwiftData
import SpartakusCore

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
    var activityTypeRaw: String?
    var activeDuration: Double?
    var hasRoute: Bool?
    var isIndoor: Bool?
    var startLatitude: Double?
    var startLongitude: Double?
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
        activityTypeRaw = workout.activityType?.rawValue
        activeDuration = workout.activeDuration
        hasRoute = workout.hasRoute
        isIndoor = workout.isIndoor
        startLatitude = workout.startLatitude
        startLongitude = workout.startLongitude
        sourceBundleID = workout.sourceBundleID
    }

    var workout: Workout? {
        guard let source = DataSource(rawValue: sourceRaw) else { return nil }
        return Workout(
            ref: SourceRef(source: source, recordID: recordID), activityName: activityName,
            category: ActivityCategory(rawValue: categoryRaw), activityType: activityTypeRaw.map(ActivityType.init(rawValue:)),
            start: start, end: end, timeZoneIdentifier: timeZoneIdentifier, energyKcal: energyKcal,
            distanceMeters: distanceMeters, activeDuration: activeDuration, hasRoute: hasRoute, isIndoor: isIndoor,
            startLatitude: startLatitude, startLongitude: startLongitude, sourceBundleID: sourceBundleID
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
final class VitalRecord {
    #Index<VitalRecord>([\.date], [\.kindRaw, \.day])
    @Attribute(.unique) var key: String
    var sourceRaw: String
    var recordID: String
    var kindRaw: String
    var date: Date
    var day: String
    var value: Double
    var sourceBundleID: String?

    init(_ vital: VitalSample) {
        key = vital.ref.description
        sourceRaw = vital.ref.source.rawValue
        recordID = vital.ref.recordID
        kindRaw = vital.kind.rawValue
        date = vital.date
        day = vital.day.description
        value = vital.value
        sourceBundleID = vital.sourceBundleID
    }

    var vital: VitalSample? {
        guard let source = DataSource(rawValue: sourceRaw), let kind = VitalKind(rawValue: kindRaw),
              let localDay = LocalDate(isoString: day) else { return nil }
        return VitalSample(ref: SourceRef(source: source, recordID: recordID), kind: kind, date: date, day: localDay,
                           value: value, sourceBundleID: sourceBundleID)
    }
}

@Model
final class MindfulRecord {
    #Index<MindfulRecord>([\.start])
    @Attribute(.unique) var key: String
    var sourceRaw: String
    var recordID: String
    var start: Date
    var end: Date
    var day: String
    var sourceBundleID: String?

    init(_ session: MindfulSession) {
        key = session.ref.description
        sourceRaw = session.ref.source.rawValue
        recordID = session.ref.recordID
        start = session.start
        end = session.end
        day = session.day.description
        sourceBundleID = session.sourceBundleID
    }

    var session: MindfulSession? {
        guard let source = DataSource(rawValue: sourceRaw), let localDay = LocalDate(isoString: day) else { return nil }
        return MindfulSession(ref: SourceRef(source: source, recordID: recordID), start: start, end: end, day: localDay,
                              sourceBundleID: sourceBundleID)
    }
}

@Model
final class DaylightRecord {
    #Index<DaylightRecord>([\.start], [\.day])
    @Attribute(.unique) var key: String
    var sourceRaw: String
    var recordID: String
    var start: Date
    var end: Date
    var minutes: Double
    var day: String
    var sourceBundleID: String?

    init(_ sample: DaylightSample) {
        key = sample.ref.description
        sourceRaw = sample.ref.source.rawValue
        recordID = sample.ref.recordID
        start = sample.start
        end = sample.end
        minutes = sample.minutes
        day = sample.day.description
        sourceBundleID = sample.sourceBundleID
    }

    var sample: DaylightSample? {
        guard let source = DataSource(rawValue: sourceRaw), let localDay = LocalDate(isoString: day) else { return nil }
        return DaylightSample(ref: SourceRef(source: source, recordID: recordID), start: start, end: end, minutes: minutes,
                              day: localDay, sourceBundleID: sourceBundleID)
    }
}

/// One journal day (`JournalEntry` as JSON). Synced through iCloud key-value storage, merged per day.
@Model
final class JournalEntryRecord {
    @Attribute(.unique) var day: String
    var payload: Data

    init(_ entry: JournalEntry) throws {
        day = entry.day.description
        payload = try JSONEncoder().encode(entry)
    }

    var entry: JournalEntry? { try? JSONDecoder().decode(JournalEntry.self, from: payload) }
}

@Model
final class JournalTagRecord {
    @Attribute(.unique) var id: String
    var payload: Data

    init(_ tag: JournalTag) throws {
        id = tag.id
        payload = try JSONEncoder().encode(tag)
    }

    var tag: JournalTag? { try? JSONDecoder().decode(JournalTag.self, from: payload) }
}

/// One goal (`Goal` as JSON), deleted ones as markers. Synced through iCloud key-value storage, merged by id.
@Model
final class GoalRecord {
    @Attribute(.unique) var id: String
    var payload: Data

    init(_ goal: Goal) throws {
        id = goal.id
        payload = try JSONEncoder().encode(goal)
    }

    var goal: Goal? { try? JSONDecoder().decode(Goal.self, from: payload) }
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
    /// The stored name of the day's exertion in the old store.
    var strain: Double
    /// Peak minute heart rate of each workout that day; input of the max HR estimate. nil = not computed yet.
    var workoutPeaks: [Double]?
    /// Lowest heart rate of the night that ended on this day (`NightNadir` as JSON), for the journal analysis.
    var nightNadir: Data?
    /// nil = computed before the lowest heart rate was cached.
    var nadirVersion: Int?
    /// nil = computed before the day's trainings were cached.
    var trainingVersion: Int?

    static let currentNadirVersion = 1
    static let currentTrainingVersion = 1

    init(day: LocalDate, trimp: Double, strain: Double, workoutPeaks: [Double], nadir: NightNadir?) {
        self.day = day.description
        self.trimp = trimp
        self.strain = strain
        self.workoutPeaks = workoutPeaks
        nightNadir = nadir.flatMap { try? JSONEncoder().encode($0) }
        nadirVersion = Self.currentNadirVersion
        trainingVersion = Self.currentTrainingVersion
    }

    var nadir: NightNadir? { nightNadir.flatMap { try? JSONDecoder().decode(NightNadir.self, from: $0) } }
}

/// A day's trainings, cached next to its `DailyLoadRecord` and recomputed with it.
@Model
final class TrainingRecord {
    #Index<TrainingRecord>([\.day], [\.start])
    @Attribute(.unique) var id: String
    var day: String
    var start: Date
    /// `Training` as JSON.
    var payload: Data

    init(_ training: Training) throws {
        id = training.id
        day = training.day.description
        start = training.start
        payload = try JSONEncoder().encode(training)
    }

    var training: Training? { try? JSONDecoder().decode(Training.self, from: payload) }
}

enum PersistenceModels {
    static let models: [any PersistentModel.Type] = [
        WorkoutRecord.self, HeartRateRecord.self, NightRecord.self, ActivityRecord.self, VitalRecord.self, MindfulRecord.self, DaylightRecord.self,
        OverrideRecord.self, AnchorRecord.self, DailyLoadRecord.self, TrainingRecord.self,
        UploadedPackageRecord.self, JournalEntryRecord.self, JournalTagRecord.self, GoalRecord.self,
    ]
}
