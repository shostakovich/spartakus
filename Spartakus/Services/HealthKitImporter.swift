import CoreLocation
import Foundation
import HealthKit
import StrainCore

/// Workouts and heart rate use anchored queries (incremental, with deletions). Sleep, HRV, resting HR and
/// active energy are derived per night/day, so they are re-read for a trailing window and replaced.
final class HealthKitImporter: HistoryBackfilling, @unchecked Sendable {
    let id = "healthkit"

    private let store: HKHealthStore
    private let timeZone: TimeZone
    private let initialHistoryDays: Int
    private let overlapDays: Int
    private let pageSize = 20_000

    static var readTypes: Set<HKObjectType> {
        let base: Set<HKObjectType> = [
            HKQuantityType(.heartRate), HKQuantityType(.restingHeartRate), HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.activeEnergyBurned), HKCategoryType(.sleepAnalysis), HKObjectType.workoutType(),
            HKCategoryType(.mindfulSession), HKQuantityType(.respiratoryRate), HKQuantityType(.oxygenSaturation),
            HKSeriesType.workoutRoute(), HKQuantityType(.timeInDaylight),
        ]
        return base.union(vitalTypes.map(\.type))
    }

    /// Few samples per day, read with a longer history than the rest, for trends.
    private static let vitalTypes: [(kind: VitalKind, type: HKQuantityType, unit: HKUnit)] = [
        (.walkingHeartRate, HKQuantityType(.walkingHeartRateAverage), HKUnit.count().unitDivided(by: .minute())),
        (.heartRateRecovery, HKQuantityType(.heartRateRecoveryOneMinute), HKUnit.count().unitDivided(by: .minute())),
        (.vo2Max, HKQuantityType(.vo2Max), HKUnit.literUnit(with: .milli).unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute()))),
    ]

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private let vitalHistoryDays: Int
    private let nightHistoryDays: Int

    init(store: HKHealthStore = HKHealthStore(), timeZone: TimeZone = .current, initialHistoryDays: Int = 120,
         vitalHistoryDays: Int = 3 * 365, nightHistoryDays: Int = 10 * 365, overlapDays: Int = 3) {
        self.store = store
        self.timeZone = timeZone
        self.initialHistoryDays = initialHistoryDays
        self.vitalHistoryDays = vitalHistoryDays
        self.nightHistoryDays = nightHistoryDays
        self.overlapDays = overlapDays
    }

    func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
    }

    /// True when some read type (e.g. one added in an update) was never asked for.
    func needsAuthorization() async -> Bool {
        (try? await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes)) == .shouldRequest
    }

    func importChanges(since anchor: SyncAnchor?) async throws -> ImportResult {
        let now = Date()
        let historyStart = LocalDate(now, in: timeZone).adding(days: -initialHistoryDays).startDate(in: timeZone)
        let windowStart = anchor?.lastSync.map { LocalDate($0, in: timeZone).adding(days: -overlapDays).startDate(in: timeZone) } ?? historyStart
        let window = DateInterval(start: windowStart, end: max(now, windowStart))
        let healthKitSources = Set(DataSource.allCases.filter(\.isHealthKit))
        var tokens = anchor?.tokens ?? [:]
        var batch = ImportBatch()

        let workouts = try await anchored(.workout(HKQuery.predicateForSamples(withStart: historyStart, end: nil)), key: "workout", tokens: &tokens)
        // Routes arrive after their workout, so recent workouts are read again.
        let recent = anchor == nil ? [] : try await samples(.workout(HKQuery.predicateForSamples(withStart: windowStart, end: nil)))
        let deletedIDs = Set(workouts.deleted.map(\.uuid))
        let changed = Dictionary((recent + workouts.added).map { ($0.uuid, $0) }) { _, added in added }.values
            .filter { !deletedIDs.contains($0.uuid) }
        for workout in changed { batch.workouts.append(await map(workout)) }
        batch.deleted += workouts.deleted.map { .healthKit(uuid: $0.uuid.uuidString) }

        let heartRateType = HKQuantityType(.heartRate)
        let heartRates = try await anchored(.quantitySample(type: heartRateType, predicate: HKQuery.predicateForSamples(withStart: historyStart, end: nil)), key: "heartRate", tokens: &tokens)
        batch.heartRates = heartRates.added.map(mapHeartRate)
        batch.deleted += heartRates.deleted.map { .healthKit(uuid: $0.uuid.uuidString) }

        let vitalStart = LocalDate(now, in: timeZone).adding(days: -vitalHistoryDays).startDate(in: timeZone)
        for vital in Self.vitalTypes {
            let key = "vital.\(vital.kind.rawValue)"
            let result = try await anchored(.quantitySample(type: vital.type, predicate: HKQuery.predicateForSamples(withStart: vitalStart, end: nil)),
                                            key: key, tokens: &tokens)
            batch.vitals += result.added.map { mapVital($0, kind: vital.kind, unit: vital.unit) }
            batch.deleted += result.deleted.map { .healthKit(uuid: $0.uuid.uuidString) }
        }

        // Mindful minutes, for the Meditation auto tag; same history as the vitals.
        let mindful = try await anchored(.categorySample(type: HKCategoryType(.mindfulSession),
                                                         predicate: HKQuery.predicateForSamples(withStart: vitalStart, end: nil)),
                                         key: "mindful", tokens: &tokens)
        batch.mindful = mindful.added.map(mapMindful)
        batch.deleted += mindful.deleted.map { .healthKit(uuid: $0.uuid.uuidString) }

        // Before access is granted the query finds nothing, and its anchor would skip the samples for good.
        if !(await needsAuthorization()) {
            let daylight = try await anchored(.quantitySample(type: HKQuantityType(.timeInDaylight),
                                                              predicate: HKQuery.predicateForSamples(withStart: vitalStart, end: nil)),
                                              key: "timeInDaylight", tokens: &tokens)
            batch.daylight = daylight.added.map(mapDaylight)
            batch.deleted += daylight.deleted.map { .healthKit(uuid: $0.uuid.uuidString) }
        }

        if anchor == nil {
            let full = DateInterval(start: historyStart, end: now)
            batch.replacing += [
                ReplaceScope(sources: healthKitSources, kind: .workout, interval: full),
                ReplaceScope(sources: healthKitSources, kind: .heartRate, interval: full),
                // Older vitals are upserted by UUID; replacing them all would mark years of days as changed.
                ReplaceScope(sources: healthKitSources, kind: .vital, interval: full),
            ]
        }

        batch.nights = try await nights(in: window)
        batch.activities = try await activeEnergy(in: window)
        batch.replacing += [
            ReplaceScope(sources: healthKitSources, kind: .night, interval: window),
            ReplaceScope(sources: healthKitSources, kind: .activity, interval: window),
        ]

        return ImportResult(batch: batch, anchor: SyncAnchor(tokens: tokens, lastSync: now))
    }

    /// Older nights in half-year chunks (the sleep-window heart-rate query grows with every night); trainings in
    /// years, with the heart rate inside them.
    func backfillChunk(_ backfill: HistoryBackfill, since anchor: SyncAnchor?) async throws -> ImportResult? {
        guard let anchor, anchor.lastSync != nil else { return nil }
        // Without access to routes every training would be stored as one without a track; nil retries later.
        if backfill.kind == .trainings, await needsAuthorization() { return nil }
        let today = LocalDate(.now, in: timeZone)
        let chunkDays = backfill.kind == .nights ? 180 : 365
        guard let range = backfill.nextChunk(tokens: anchor.tokens, today: today, historyDays: nightHistoryDays,
                                             regularHistoryDays: initialHistoryDays, chunkDays: chunkDays) else { return nil }
        let interval = HistoryBackfill.interval(range, in: timeZone)
        let healthKitSources = Set(DataSource.allCases.filter(\.isHealthKit))
        let batch = switch backfill.kind {
        case .nights:
            ImportBatch(nights: try await nights(in: interval),
                        replacing: [ReplaceScope(sources: healthKitSources, kind: .night, interval: interval)])
        case .trainings:
            try await trainings(in: interval, withHeartRate: !backfill.rereadsRegularWindow(anchor.tokens), sources: healthKitSources)
        }
        var next = anchor
        backfill.markCovered(&next.tokens, from: range.lowerBound)
        return ImportResult(batch: batch, anchor: next)
    }

    private func trainings(in interval: DateInterval, withHeartRate: Bool, sources: Set<DataSource>) async throws -> ImportBatch {
        let found = try await samples(.workout(HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)))
            .filter { interval.start <= $0.startDate && $0.startDate < interval.end }
        var workouts: [Workout] = []
        var heartRates: [SourceRef: HeartRateSample] = [:]
        for record in found {
            let workout = await map(record)
            workouts.append(workout)
            // One query per training keeps a year of second-by-second samples out of memory.
            if withHeartRate {
                let predicate = HKQuery.predicateForSamples(withStart: record.startDate, end: record.endDate, options: .strictStartDate)
                let raw = try await samples(.quantitySample(type: HKQuantityType(.heartRate), predicate: predicate))
                for sample in WorkoutHeartRate.condense(raw.map(mapHeartRate), inside: [workout]) { heartRates[sample.ref] = sample }
            }
        }
        return ImportBatch(workouts: workouts, heartRates: Array(heartRates.values),
                           replacing: [ReplaceScope(sources: sources, kind: .workout, interval: interval)])
    }

    // MARK: Background delivery

    private static var observedTypes: [(type: HKSampleType, frequency: HKUpdateFrequency)] {
        [
            (HKObjectType.workoutType(), .immediate),
            (HKCategoryType(.sleepAnalysis), .hourly),
            (HKQuantityType(.heartRateVariabilitySDNN), .hourly),
            (HKQuantityType(.restingHeartRate), .hourly),
            (HKQuantityType(.heartRateRecoveryOneMinute), .hourly),
        ]
    }

    /// Wakes the app when Health gets new workouts, sleep or HRV, also in the background.
    /// `onChange` must finish its sync before returning; HealthKit waits for it.
    func observeChanges(_ onChange: @escaping @Sendable () async -> Void) async {
        for (type, frequency) in Self.observedTypes {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                guard error == nil else { completion(); return }
                let done = UncheckedCompletion(completion)
                Task {
                    await onChange()
                    done.call()
                }
            }
            store.execute(query)
            try? await store.enableBackgroundDelivery(for: type, frequency: frequency)
        }
    }

    /// HealthKit's completion handler isn't Sendable; it is called exactly once, after the sync.
    private struct UncheckedCompletion: @unchecked Sendable {
        let call: () -> Void
        init(_ call: @escaping () -> Void) { self.call = call }
    }

    // MARK: Anchored queries

    private func anchored<Sample: HKSample>(_ predicate: HKSamplePredicate<Sample>, key: String, tokens: inout [String: Data]) async throws
        -> (added: [Sample], deleted: [HKDeletedObject]) {
        var anchor = tokens[key].flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        var added: [Sample] = []
        var deleted: [HKDeletedObject] = []
        while true {
            let descriptor = HKAnchoredObjectQueryDescriptor(predicates: [predicate], anchor: anchor, limit: pageSize)
            let result = try await descriptor.result(for: store)
            added += result.addedSamples
            deleted += result.deletedObjects
            anchor = result.newAnchor
            if result.addedSamples.count + result.deletedObjects.count < pageSize { break }
        }
        if let anchor {
            tokens[key] = try NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
        }
        return (added, deleted)
    }

    // MARK: Window queries

    private func samples<Sample: HKSample>(_ predicate: HKSamplePredicate<Sample>) async throws -> [Sample] {
        try await HKSampleQueryDescriptor(predicates: [predicate], sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)
    }

    private func nights(in window: DateInterval) async throws -> [NightlyRecovery] {
        let extended = HKQuery.predicateForSamples(withStart: window.start.addingTimeInterval(-86_400), end: window.end)
        let sleep = try await samples(.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: extended))
        let hrv = try await samples(.quantitySample(type: HKQuantityType(.heartRateVariabilitySDNN), predicate: extended))
        let resting = try await samples(.quantitySample(type: HKQuantityType(.restingHeartRate), predicate: extended))
        let heartRate = try await samples(.quantitySample(type: HKQuantityType(.heartRate), predicate: sleepWindows(sleep)))
        let respiratory = try await samples(.quantitySample(type: HKQuantityType(.respiratoryRate), predicate: extended))
        let oxygen = try await samples(.quantitySample(type: HKQuantityType(.oxygenSaturation), predicate: sleepWindows(sleep)))

        let bpm = HKUnit.count().unitDivided(by: .minute())
        return SleepSessionBuilder(timeZone: timeZone).nights(
            sleep: sleep.compactMap(mapSleep),
            hrv: hrv.map { raw($0, unit: .secondUnit(with: .milli)) },
            restingHeartRate: resting.map { raw($0, unit: bpm) },
            heartRate: heartRate.map { raw($0, unit: bpm) },
            respiratoryRate: respiratory.map { raw($0, unit: bpm) },
            oxygenSaturation: oxygen.map { raw($0, unit: .percent()) }
        )
        .filter { window.contains($0.sleepEnd) }
    }

    private func sleepWindows(_ sleep: [HKCategorySample]) -> NSPredicate {
        let byNight = Dictionary(grouping: sleep) { LocalDate($0.endDate, in: timeZone) }
        let windows = byNight.values.map { samples in
            HKQuery.predicateForSamples(withStart: samples.map(\.startDate).min(), end: samples.map(\.endDate).max())
        }
        return windows.isEmpty ? HKQuery.predicateForSamples(withStart: .distantPast, end: .distantPast) : NSCompoundPredicate(orPredicateWithSubpredicates: windows)
    }

    private func activeEnergy(in window: DateInterval) async throws -> [DailyActivity] {
        let firstDay = LocalDate(window.start, in: timeZone)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.activeEnergyBurned), predicate: HKQuery.predicateForSamples(withStart: firstDay.startDate(in: timeZone), end: window.end)),
            options: .cumulativeSum, anchorDate: firstDay.startDate(in: timeZone), intervalComponents: DateComponents(day: 1)
        )
        let collection = try await descriptor.result(for: store)
        return collection.statistics().compactMap { statistics in
            guard let sum = statistics.sumQuantity() else { return nil }
            let day = LocalDate(statistics.startDate, in: timeZone)
            return DailyActivity(ref: SourceRef(source: .otherHealthKit, recordID: "activeEnergy|\(day)"), day: day,
                                 activeEnergyKcal: sum.doubleValue(for: .kilocalorie()))
        }
    }

    // MARK: Mapping

    private func sourceInfo(_ sample: HKSample) -> HealthKitSourceInfo {
        HealthKitSourceInfo(bundleID: sample.sourceRevision.source.bundleIdentifier, productType: sample.sourceRevision.productType)
    }

    private func map(_ workout: HKWorkout) async -> Workout {
        let info = sourceInfo(workout)
        let distanceTypes: [HKQuantityTypeIdentifier] = [.distanceWalkingRunning, .distanceCycling, .distanceSwimming, .distanceDownhillSnowSports]
        let distance = distanceTypes.lazy.compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .meter()) }.first
        let type = workout.workoutActivityType.activityType
        let route = try? await routeFacts(of: workout)
        return Workout(
            ref: SourceRef(source: HealthKitSourceClassifier.classify(info), recordID: workout.uuid.uuidString),
            activityName: type.label, category: type.category, activityType: type,
            start: workout.startDate, end: workout.endDate,
            timeZoneIdentifier: workout.metadata?[HKMetadataKeyTimeZone] as? String,
            energyKcal: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
            distanceMeters: distance, activeDuration: workout.duration > 0 ? workout.duration : nil,
            hasRoute: route?.hasRoute, isIndoor: workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool,
            startLatitude: route?.start?.latitude, startLongitude: route?.start?.longitude,
            sourceBundleID: info.bundleID
        )
    }

    private struct RouteFacts {
        var hasRoute: Bool
        var start: CLLocationCoordinate2D?
    }

    /// Stops after the first location: the start is all the app needs.
    private func routeFacts(of workout: HKWorkout) async throws -> RouteFacts {
        let routes = try await HKSampleQueryDescriptor(predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))],
                                                       sortDescriptors: [], limit: 1).result(for: store)
        guard let route = routes.first else { return RouteFacts(hasRoute: false) }
        for try await location in HKWorkoutRouteQueryDescriptor(route).results(for: store) {
            return RouteFacts(hasRoute: true, start: location.coordinate)
        }
        return RouteFacts(hasRoute: true)
    }

    private func mapHeartRate(_ sample: HKQuantitySample) -> HeartRateSample {
        let info = sourceInfo(sample)
        return HeartRateSample(
            ref: SourceRef(source: HealthKitSourceClassifier.classify(info), recordID: sample.uuid.uuidString),
            timestamp: sample.startDate, bpm: sample.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())),
            context: .allDay, sourceBundleID: info.bundleID
        )
    }

    private func mapVital(_ sample: HKQuantitySample, kind: VitalKind, unit: HKUnit) -> VitalSample {
        let info = sourceInfo(sample)
        return VitalSample(
            ref: SourceRef(source: HealthKitSourceClassifier.classify(info), recordID: sample.uuid.uuidString),
            kind: kind, date: sample.startDate, day: LocalDate(sample.startDate, in: timeZone),
            value: sample.quantity.doubleValue(for: unit), sourceBundleID: info.bundleID
        )
    }

    private func mapMindful(_ sample: HKCategorySample) -> MindfulSession {
        let info = sourceInfo(sample)
        return MindfulSession(ref: SourceRef(source: HealthKitSourceClassifier.classify(info), recordID: sample.uuid.uuidString),
                              start: sample.startDate, end: sample.endDate, day: LocalDate(sample.startDate, in: timeZone),
                              sourceBundleID: info.bundleID)
    }

    private func mapDaylight(_ sample: HKQuantitySample) -> DaylightSample {
        let info = sourceInfo(sample)
        return DaylightSample(ref: SourceRef(source: HealthKitSourceClassifier.classify(info), recordID: sample.uuid.uuidString),
                              start: sample.startDate, end: sample.endDate, minutes: sample.quantity.doubleValue(for: .minute()),
                              day: LocalDate(sample.startDate, in: timeZone), sourceBundleID: info.bundleID)
    }

    private func mapSleep(_ sample: HKCategorySample) -> RawSleepSample? {
        let stage: SleepStage
        switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
        case .inBed: stage = .inBed
        case .awake: stage = .awake
        case .asleepCore, .asleepDeep, .asleepREM, .asleepUnspecified: stage = .asleep
        default: return nil
        }
        return RawSleepSample(uuid: sample.uuid.uuidString, start: sample.startDate, end: sample.endDate, stage: stage, source: sourceInfo(sample))
    }

    private func raw(_ sample: HKQuantitySample, unit: HKUnit) -> RawQuantitySample {
        RawQuantitySample(uuid: sample.uuid.uuidString, start: sample.startDate, value: sample.quantity.doubleValue(for: unit), source: sourceInfo(sample))
    }
}
