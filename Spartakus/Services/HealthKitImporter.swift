import CoreLocation
import Foundation
import HealthKit
import SpartakusCore

/// Workouts and heart rate use anchored queries (incremental, with deletions). Sleep, HRV, resting HR and
/// active energy are derived per night/day, so they are re-read for a trailing window and replaced.
///
/// Heart rate is kept at the source's own resolution. Health reports deleted heart rate only by UUID, which a
/// stored series doesn't keep, so a deletion re-reads the last week instead. The first sync reads only recent heart
/// rate; the rest comes with the history, a chunk at a time.
final class HealthKitImporter: HistoryBackfilling, @unchecked Sendable {
    let id = "healthkit"

    private let store: HKHealthStore
    private let timeZone: TimeZone
    private let initialHistoryDays: Int
    private let overlapDays: Int
    /// All-day heart rate the first sync reads; the heart rate history goes back from there.
    private let recentHeartRateDays: Int
    /// Re-read and replaced when Health reports deleted heart rate.
    private let heartRateDeletionDays = 7
    private let pageSize = 20_000
    /// The start of the stored track of each recording that has one, so its route isn't read again.
    private let trackStarts: @Sendable ([SourceRef]) async -> [SourceRef: Coordinate]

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
         vitalHistoryDays: Int = 3 * 365, nightHistoryDays: Int = 10 * 365, overlapDays: Int = 3, recentHeartRateDays: Int = 14,
         trackStarts: @escaping @Sendable ([SourceRef]) async -> [SourceRef: Coordinate] = { _ in [:] }) {
        self.store = store
        self.timeZone = timeZone
        self.initialHistoryDays = initialHistoryDays
        self.vitalHistoryDays = vitalHistoryDays
        self.nightHistoryDays = nightHistoryDays
        self.overlapDays = overlapDays
        self.recentHeartRateDays = recentHeartRateDays
        self.trackStarts = trackStarts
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
        // Routes arrive after their workout, so recent workouts are read again; their tracks only until one is stored.
        let recent = anchor == nil ? [] : try await samples(.workout(HKQuery.predicateForSamples(withStart: windowStart, end: nil)))
        let deletedIDs = Set(workouts.deleted.map(\.uuid))
        let changed = Dictionary((recent + workouts.added).map { ($0.uuid, $0) }) { _, added in added }.values
            .filter { !deletedIDs.contains($0.uuid) }
        let (mapped, tracks) = await map(Array(changed))
        batch.workouts = mapped
        batch.tracks = tracks
        batch.deleted += workouts.deleted.map { .healthKit(uuid: $0.uuid.uuidString) }

        // The first sync reads only recent heart rate; after it the anchor follows everything Health adds.
        let isFirstHeartRateSync = tokens["heartRate"] == nil
        let heartRateStart = isFirstHeartRateSync ? LocalDate(now, in: timeZone).adding(days: -recentHeartRateDays).startDate(in: timeZone) : historyStart
        let anchoredHeartRate = try await anchoredHeartRates(since: heartRateStart, tokens: &tokens)
        batch.heartRates = anchoredHeartRate.added
        batch.deleted += anchoredHeartRate.deleted.map { .healthKit(uuid: $0.uuid.uuidString) }
        if !anchoredHeartRate.deleted.isEmpty {
            let reread = DateInterval(start: LocalDate(now, in: timeZone).adding(days: -heartRateDeletionDays).startDate(in: timeZone), end: now)
            batch.heartRates += try await heartRates(in: reread, context: .allDay)
            batch.replacing.append(ReplaceScope(sources: healthKitSources, kind: .heartRate, interval: reread))
        }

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
            // An empty read (access revoked, say) never removes what is stored.
            if !batch.workouts.isEmpty { batch.replacing.append(ReplaceScope(sources: healthKitSources, kind: .workout, interval: full)) }
            if !batch.heartRates.isEmpty {
                batch.replacing.append(ReplaceScope(sources: healthKitSources, kind: .heartRate,
                                                    interval: DateInterval(start: heartRateStart, end: max(now, heartRateStart))))
            }
            // Older vitals are upserted by UUID; replacing them all would mark years of days as changed.
            if !batch.vitals.isEmpty { batch.replacing.append(ReplaceScope(sources: healthKitSources, kind: .vital, interval: full)) }
        }

        // Nights only where their samples changed: most wakes bring nothing new for them.
        if let nightWindow = try await changedNights(in: window, firstSync: anchor == nil, now: now, tokens: &tokens) {
            batch.nights = try await nights(in: nightWindow)
            batch.replacing.append(ReplaceScope(sources: healthKitSources, kind: .night, interval: nightWindow))
        }
        batch.activities = try await activeEnergy(in: window)
        batch.replacing.append(ReplaceScope(sources: healthKitSources, kind: .activity, interval: window))

        return ImportResult(batch: batch, anchor: SyncAnchor(tokens: tokens, lastSync: now))
    }

    /// The types a night is built from, besides heart rate.
    private static let nightTypes: [(key: String, type: HKSampleType)] = [
        ("night.sleep", HKCategoryType(.sleepAnalysis)), ("night.hrv", HKQuantityType(.heartRateVariabilitySDNN)),
        ("night.resting", HKQuantityType(.restingHeartRate)), ("night.respiratory", HKQuantityType(.respiratoryRate)),
        ("night.oxygen", HKQuantityType(.oxygenSaturation)),
    ]

    /// The whole window is read at least this often, for heart rate that reached a night after its sleep samples.
    private static let fullNightReadInterval: TimeInterval = 12 * 3600

    /// The part of `window` whose nights must be read again, nil when none changed. Anchored queries over the night
    /// types tell which days got samples; a deletion, the first sync or twelve hours since the last full read read the
    /// whole window. Watches and rings write a night's heart rate with its sleep, so new heart rate alone doesn't count.
    private func changedNights(in window: DateInterval, firstSync: Bool, now: Date, tokens: inout [String: Data]) async throws -> DateInterval? {
        var days = Set<LocalDate>()
        let lastFullRead = tokens["night.fullRead"].flatMap { Double(String(decoding: $0, as: UTF8.self)) }.map(Date.init(timeIntervalSince1970:))
        var readAll = firstSync || lastFullRead.map { now.timeIntervalSince($0) >= Self.fullNightReadInterval } ?? true
        for night in Self.nightTypes {
            let isNew = tokens[night.key] == nil
            let result = try await anchored(HKSamplePredicate<HKSample>.sample(type: night.type, predicate: HKQuery.predicateForSamples(withStart: window.start, end: nil)),
                                            key: night.key, tokens: &tokens)
            // A type read for the first time (an update) delivers its whole window.
            readAll = readAll || isNew || !result.deleted.isEmpty
            for sample in result.added {
                days.formUnion([LocalDate(sample.startDate, in: timeZone), LocalDate(sample.endDate, in: timeZone)])
            }
        }
        if readAll {
            tokens["night.fullRead"] = Data(String(now.timeIntervalSince1970).utf8)
            return window
        }
        let inWindow = days.filter { window.contains($0.startDate(in: timeZone)) || window.contains($0.adding(days: 1).startDate(in: timeZone)) }
        guard let first = inWindow.min(), let last = inWindow.max() else { return nil }
        // A night ends on the day after it began; the day before the first sample may hold its start.
        let start = max(window.start, first.startDate(in: timeZone))
        let end = min(window.end, last.adding(days: 2).startDate(in: timeZone))
        return end > start ? DateInterval(start: start, end: end) : nil
    }

    /// Older nights in half-year chunks (the sleep-window heart-rate query grows with every night); trainings in
    /// quarters, with the heart rate inside them at full resolution and their tracks; all-day heart rate in two
    /// weeks, about a hundred thousand samples.
    func backfillChunk(_ backfill: HistoryBackfill, since anchor: SyncAnchor?) async throws -> ImportResult? {
        guard let anchor, anchor.lastSync != nil else { return nil }
        // Without access to routes every training would be stored as one without a track; nil retries later.
        if backfill.kind == .trainings, await needsAuthorization() { return nil }
        let today = LocalDate(.now, in: timeZone)
        let chunkDays = switch backfill.kind {
        case .nights: 180
        case .trainings: 90
        case .heartRate: 14
        }
        let regularDays = backfill.kind == .heartRate ? recentHeartRateDays : initialHistoryDays
        guard let range = backfill.nextChunk(tokens: anchor.tokens, today: today, historyDays: nightHistoryDays,
                                             regularHistoryDays: regularDays, chunkDays: chunkDays) else { return nil }
        let interval = HistoryBackfill.interval(range, in: timeZone)
        let healthKitSources = Set(DataSource.allCases.filter(\.isHealthKit))
        let batch = switch backfill.kind {
        case .nights:
            ImportBatch(nights: try await nights(in: interval),
                        replacing: [ReplaceScope(sources: healthKitSources, kind: .night, interval: interval)])
        case .trainings:
            try await trainings(in: interval, withHeartRate: !backfill.rereadsRegularWindow(anchor.tokens), sources: healthKitSources)
        case .heartRate:
            try await heartRateChunk(in: interval, sources: healthKitSources)
        }
        var next = anchor
        backfill.markCovered(&next.tokens, from: range.lowerBound)
        return ImportResult(batch: batch, anchor: next)
    }

    /// An empty read (access revoked, say) never removes what is stored.
    private func heartRateChunk(in interval: DateInterval, sources: Set<DataSource>) async throws -> ImportBatch {
        let samples = try await heartRates(in: interval, context: .allDay)
        return ImportBatch(heartRates: samples, replacing: samples.isEmpty ? [] : [ReplaceScope(sources: sources, kind: .heartRate, interval: interval)])
    }

    private func trainings(in interval: DateInterval, withHeartRate: Bool, sources: Set<DataSource>) async throws -> ImportBatch {
        let found = try await samples(.workout(HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)))
            .filter { interval.start <= $0.startDate && $0.startDate < interval.end }
        let (workouts, tracks) = await map(found)
        var heartRates: [HeartRateSample] = []
        if withHeartRate {
            // One query per training keeps the hours between trainings out of memory.
            for record in found {
                heartRates += try await self.heartRates(in: DateInterval(start: record.startDate, end: max(record.startDate, record.endDate)), context: .workout)
            }
        }
        return ImportBatch(workouts: workouts, heartRates: heartRates, tracks: tracks,
                           replacing: [ReplaceScope(sources: sources, kind: .workout, interval: interval)])
    }

    // MARK: Heart rate

    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    /// The anchored query over heart rate, each page turned into series samples right away, so the Health objects of
    /// a long first read don't pile up.
    private func anchoredHeartRates(since start: Date, tokens: inout [String: Data]) async throws -> (added: [HeartRateSample], deleted: [HKDeletedObject]) {
        let predicate = HKSamplePredicate.quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: start, end: nil))
        var anchor = tokens["heartRate"].flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        var added: [HeartRateSample] = []
        var deleted: [HKDeletedObject] = []
        while true {
            let result = try await HKAnchoredObjectQueryDescriptor(predicates: [predicate], anchor: anchor, limit: pageSize).result(for: store)
            added += try await expand(result.addedSamples, context: .allDay)
            deleted += result.deletedObjects
            anchor = result.newAnchor
            if result.addedSamples.count + result.deletedObjects.count < pageSize { break }
        }
        if let anchor {
            tokens["heartRate"] = try NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
        }
        return (added, deleted)
    }

    /// Every heart-rate measurement inside `interval`, also from series samples that started before it.
    private func heartRates(in interval: DateInterval, context: HeartRateContext) async throws -> [HeartRateSample] {
        let predicate = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)
        return try await expand(try await samples(.quantitySample(type: HKQuantityType(.heartRate), predicate: predicate)), context: context)
            .filter { interval.start <= $0.timestamp && $0.timestamp <= interval.end }
    }

    /// A sample that stands for several measurements (`count > 1`, e.g. a series a watch wrote at once) is expanded
    /// into each measurement at its own time.
    private func expand(_ samples: [HKQuantitySample], context: HeartRateContext) async throws -> [HeartRateSample] {
        let series = samples.filter { $0.count > 1 }
        var result = samples.filter { $0.count <= 1 }.map { sample(from: $0, at: $0.startDate, bpm: $0.quantity.doubleValue(for: Self.bpm), context: context) }
        guard !series.isEmpty else { return result }
        let predicate = HKSamplePredicate.quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForObjects(with: Set(series.map(\.uuid))))
        for try await measurement in HKQuantitySeriesSampleQueryDescriptor(predicate: predicate, options: [.includeSample]).results(for: store) {
            guard let owner = measurement.sample else { continue }
            result.append(sample(from: owner, at: measurement.dateInterval.start, bpm: measurement.quantity.doubleValue(for: Self.bpm), context: context))
        }
        return result
    }

    private func sample(from owner: HKQuantitySample, at time: Date, bpm: Double, context: HeartRateContext) -> HeartRateSample {
        let info = sourceInfo(owner)
        return HeartRateSample(seriesSource: HealthKitSourceClassifier.classify(info), bundleID: info.bundleID, timestamp: time, bpm: bpm, context: context)
    }

    // MARK: Measurements

    /// Heart rate inside the last `limit` trainings, per source: how finely each one records, and whether Health
    /// hands out series samples. For the measurements under Synchronisierung.
    func heartRateResolution(trainings limit: Int = 20) async throws -> [HeartRateResolution] {
        let workouts = try await HKSampleQueryDescriptor(predicates: [.workout()], sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
                                                         limit: limit).result(for: store)
        var observations: [HeartRateResolution.Observation] = []
        for workout in workouts {
            let predicate = HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate, options: .strictStartDate)
            for sample in try await samples(.quantitySample(type: HKQuantityType(.heartRate), predicate: predicate)) {
                let info = sourceInfo(sample)
                observations.append(HeartRateResolution.Observation(
                    workoutID: workout.uuid.uuidString, source: HealthKitSourceClassifier.classify(info), bundleID: info.bundleID,
                    timestamp: sample.startDate, count: sample.count
                ))
            }
        }
        return HeartRateResolution.survey(observations)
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

    /// Wakes the app when Health gets new workouts, sleep or HRV, also in the background. `onChange` gets whether
    /// the change was a workout (worth uploading right away) and must finish its sync before returning; HealthKit
    /// waits for it.
    func observeChanges(_ onChange: @escaping @Sendable (_ isWorkout: Bool) async -> Void) async {
        for (type, frequency) in Self.observedTypes {
            let isWorkout = type == HKObjectType.workoutType()
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                guard error == nil else { completion(); return }
                let done = UncheckedCompletion(completion)
                Task {
                    await onChange(isWorkout)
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

    /// Recordings with their tracks: a recording whose track is stored keeps it without reading its route again.
    private func map(_ records: [HKWorkout]) async -> (workouts: [Workout], tracks: [WorkoutTrack]) {
        let refs = records.map { SourceRef(source: HealthKitSourceClassifier.classify(sourceInfo($0)), recordID: $0.uuid.uuidString) }
        let known = await trackStarts(refs)
        var workouts: [Workout] = [], tracks: [WorkoutTrack] = []
        for (record, ref) in zip(records, refs) {
            var start = known[ref]
            var hasRoute: Bool? = start != nil ? true : nil
            if start == nil, let track = try? await track(of: record, ref: ref) {
                hasRoute = !track.points.isEmpty
                start = track.start
                if hasRoute == true { tracks.append(track) }
            }
            workouts.append(map(record, ref: ref, hasRoute: hasRoute, start: start))
        }
        return (workouts, tracks)
    }

    private func map(_ workout: HKWorkout, ref: SourceRef, hasRoute: Bool?, start: Coordinate?) -> Workout {
        let info = sourceInfo(workout)
        let distanceTypes: [HKQuantityTypeIdentifier] = [.distanceWalkingRunning, .distanceCycling, .distanceSwimming, .distanceDownhillSnowSports]
        let distance = distanceTypes.lazy.compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .meter()) }.first
        let type = workout.workoutActivityType.activityType
        return Workout(
            ref: ref, activityName: type.label, category: type.category, activityType: type,
            start: workout.startDate, end: workout.endDate,
            timeZoneIdentifier: workout.metadata?[HKMetadataKeyTimeZone] as? String,
            energyKcal: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
            distanceMeters: distance, activeDuration: workout.duration > 0 ? workout.duration : nil,
            hasRoute: hasRoute, isIndoor: workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool,
            startLatitude: start?.latitude, startLongitude: start?.longitude,
            sourceBundleID: info.bundleID
        )
    }

    /// Every location of every route of the workout (a paused workout can have several), in time order; a track
    /// without points when the workout has no route.
    private func track(of workout: HKWorkout, ref: SourceRef) async throws -> WorkoutTrack {
        let routes = try await HKSampleQueryDescriptor(predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))],
                                                       sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)
        var points: [WorkoutTrack.Point] = []
        for route in routes {
            for try await location in HKWorkoutRouteQueryDescriptor(route).results(for: store) {
                points.append(WorkoutTrack.Point(time: location.timestamp, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                                                 altitude: location.verticalAccuracy >= 0 ? location.altitude : nil))
            }
        }
        return WorkoutTrack(workout: ref, points: points)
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
