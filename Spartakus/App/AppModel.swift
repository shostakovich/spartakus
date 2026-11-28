import Foundation
import Observation
import SwiftData
import StrainCore

@Observable
@MainActor
final class AppModel {
    let settings: AppSettings
    let store: DataStore
    /// Invented data instead of Health, Oura and iCloud; none of them exists then.
    private let demo: DemoData?
    private let healthKit: HealthKitImporter?
    private var ouraAuth: OuraAuthenticator?
    private let cloudStore: CloudKitPackageStore?
    private let cloudSettings: CloudSettingsSync?
    private var defaults: UserDefaults { settings.defaults }

    var selectedDay = LocalDate(.now, in: .current)
    private(set) var dashboard: Dashboard?
    private(set) var activeEnergy: Double?
    private(set) var loadSeries: [TrainingLoadPoint] = []
    private(set) var dailyStrain: [LocalDate: Double] = [:]
    private(set) var weeklyGoal: WeeklyLoadGoal?
    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    /// What went wrong in the background, by source (an importer's id, `push`, `icloud`, `local`). Shown under
    /// Synchronisierung; never raised as a message.
    private(set) var syncFailures: [String: Problem] = [:]
    private(set) var isOuraConnected = false
    private(set) var ouraTokenExpiry: Date?
    private(set) var lastUpload: (date: Date, days: Int)?
    private(set) var workoutPeaks: [WorkoutPeak] = []
    /// Resolved nights of the last two months, for the heart-rate settings.
    private(set) var recentNights: [ResolvedNight] = []
    private(set) var dayVitals: [VitalKind: (value: Double?, baseline: Double?)] = [:]
    /// The seven days through the selected day, oldest first.
    private(set) var daylightWeek: [DaylightDay] = []
    /// Daylight minutes per day from the start of last year through today, for daylight goals; refreshed with the trainings.
    private(set) var daylightByDay: [LocalDate: Double] = [:]
    private(set) var trends: TrendSummary?
    /// Every cached training, oldest first; refreshed with the trends, and when the Training tab opens with none loaded.
    private(set) var trainings: [Training] = []
    /// Which sports have a colour of their own, from all trainings: the same on Heute, in Training and in its charts.
    private(set) var sportPalette = SportPalette(sports: [])
    private(set) var healthNeedsAuthorization = false
    private(set) var journal = Journal()
    private(set) var goals = GoalSet()
    /// Auto tags and the impact analysis over the whole history; refreshed with the trends.
    private(set) var journalInsights: JournalInsights?
    /// The metrics settings the cached loads were computed with.
    private(set) var appliedMetrics: MetricsSettings
    /// Where a message about a failed action is shown; on the Mac the settings are a window of their own.
    enum ProblemScope { case main, settings }
    /// Something the user just asked for failed. Background failures go to `syncFailures`.
    var problem: (problem: Problem, scope: ProblemScope)?

    var isHealthKitAvailable: Bool { healthKit != nil }
    var engine: MetricsEngine { MetricsEngine(settings: settings.metrics) }
    var today: LocalDate { LocalDate(.now, in: .current) }

    init(container: ModelContainer, settings: AppSettings = AppSettings(), demo: DemoData? = nil) {
        self.settings = settings
        self.demo = demo
        appliedMetrics = settings.metrics
        store = DataStore(modelContainer: container)
        let isLive = demo == nil
        healthKit = isLive && HealthKitImporter.isAvailable ? HealthKitImporter() : nil
        cloudStore = isLive ? CloudKitPackageStore() : nil
        cloudSettings = isLive ? CloudSettingsSync() : nil
        if isLive { ouraAuth = makeOuraAuth() }
    }

    func start() async {
        await prepare()
        await refresh()
        // Stores from before medication phases or the journal lack workout peaks or the lowest night heart rate;
        // one full pass fills them in.
        if (try? await store.hasDerivedMetrics()) == false { await recomputeAll() }
        await refreshJournal()
        await refreshGoals()
        // The sport colours on Heute need the trainings before the first sync ends.
        await refreshTrainings()
        await sync()
        if let invented = DemoMode.problem {
            problem = (invented, DemoMode.problemInSettings ? .settings : .main)
            syncFailures["icloud"] = invented
        }
    }

    private var preparation: Task<Void, Never>?

    /// Everything a sync needs, also when iOS launches the app in the background (called from the app's init).
    /// Runs once; later callers wait for it.
    func prepare() async {
        if preparation == nil {
            preparation = Task { await self.prepareOnce() }
        }
        await preparation?.value
    }

    private func prepareOnce() async {
        if let demo { journal = (try? await store.merge(journal: demo.journal)) ?? journal }
        cloudSettings?.start { [weak self] in
            Task { await self?.pullCloudSettings() }
        }
        await pullCloudSettings()
        await refreshOuraStatus()
        healthNeedsAuthorization = await healthKit?.needsAuthorization() ?? false
        if settings.deviceRole == .source, let healthKit {
            await healthKit.observeChanges { [weak self] in await self?.backgroundSync(reason: "health") }
        }
        if settings.deviceRole == .receiver, let cloudStore {
            do { try await cloudStore.subscribeToChanges() } catch { syncFailures["push"] = Problem(error) }
        }
    }

    // MARK: Sync

    /// Older nights and trainings and the rest of the iCloud upload, after the regular sync.
    enum HistoryState: Equatable {
        case pending
        case loading(HistoryBackfill.Kind, reachedBack: LocalDate?)
        case uploading
        case complete
    }

    private(set) var history: HistoryState = .pending
    private var historyTask: Task<Bool, Never>?

    private var isSource: Bool { demo == nil && settings.deviceRole == .source }

    private func importers() -> [any SourceImporter] {
        if let demo { return DemoMode.isEmpty ? [] : [DemoImporter(data: demo)] }
        guard isSource else { return cloudStore.map { [CloudImporter(remote: $0)] } ?? [] }
        var importers: [any SourceImporter] = []
        if let healthKit { importers.append(healthKit) }
        if isOuraConnected, let ouraAuth {
            importers.append(OuraImporter(client: OuraAPIClient(http: URLSession.shared, tokens: ouraAuth)))
        }
        return importers
    }

    /// Stage 1 (what Heute needs) right away, then stage 2 (history) continues while the app is open.
    func sync(full: Bool = false) async {
        guard !isSyncing else { return }
        await stopHistoryWork()
        isSyncing = true
        await BackgroundTime.extend("sync") { await self.syncRecent(full: full) }
        await syncAgainIfRequested()
        isSyncing = false
        startHistoryWork()
    }

    /// A push that arrived during a sync: one more regular pass afterwards.
    private var syncRequested = false

    private func syncAgainIfRequested() async {
        while syncRequested {
            syncRequested = false
            await syncRecent(full: false)
        }
    }

    /// Stage 1 only: from HealthKit background delivery, CloudKit push and background refresh.
    /// Health wakes the app for every changed type at once, so those calls are throttled.
    func backgroundSync(reason: String) async {
        await prepare()
        if reason == "health", let lastSync, Date.now.timeIntervalSince(lastSync) < 60 { return }
        guard !isSyncing else {
            // Health changes are picked up by the anchors on the next run anyway; a push may have no next trigger.
            if reason == "push" { syncRequested = true }
            return
        }
        isSyncing = true
        await BackgroundTime.extend("sync.\(reason)") {
            await self.syncRecent(full: false)
            await self.syncAgainIfRequested()
        }
        isSyncing = false
        startHistoryWork()
        BackgroundScheduler.schedule(historyPending: history != .complete)
    }

    /// Stage 1 and 2 in a background processing task. Returns true when the history is complete.
    func backgroundHistory() async -> Bool {
        await prepare()
        await stopHistoryWork()
        if !isSyncing {
            isSyncing = true
            await syncRecent(full: false)
            isSyncing = false
        }
        return await runHistoryWork()
    }

    private func note(_ error: any Error) {
        syncFailures["local"] = Problem(error)
    }

    /// Regular import, recompute, refresh; only then the upload of the recently changed days.
    private func syncRecent(full: Bool) async {
        let importers = importers()
        guard !importers.isEmpty else { return }

        let report = await SyncCoordinator(importers: importers, store: store).sync(fullResync: full)
        syncFailures = report.failures
        lastSync = .now
        do {
            var days = report.affectedDays.union([today, today.adding(days: -1)])
            if full, let first = try await store.earliestDataDay() {
                days.formUnion(LocalDate.range(first, through: today))
            }
            try await store.recomputeLoads(days: days, engine: engine)
        } catch {
            note(error)
        }
        await refreshOuraStatus()
        await refresh()
        if full { history = .pending }
        if isSource {
            if full { try? await store.resetUploadedHashes() }
            markForUpload(report.affectedDays.union(report.vitalDays).union([today, today.adding(days: -1)]))
            if await uploadPending(limit: 30) != true, history == .complete { history = .pending }
        }
        await refreshTrends()
    }

    private func startHistoryWork() {
        guard historyTask == nil, isSource, history != .complete else { return }
        historyTask = Task {
            let complete = await runHistoryWork()
            historyTask = nil
            return complete
        }
    }

    private func stopHistoryWork() async {
        guard let task = historyTask else { return }
        task.cancel()
        _ = await task.value
        historyTask = nil
    }

    /// Older nights, then older trainings chunk by chunk (each recomputed and visible right away), then the
    /// remaining day packages in portions. Stops between steps when cancelled; the next run continues there.
    private func runHistoryWork() async -> Bool {
        guard isSource else { return true }
        let coordinator = SyncCoordinator(importers: importers(), store: store)
        history = .loading(.nights, reachedBack: nil)
        while !Task.isCancelled {
            let step = await coordinator.backfillStep()
            for (id, failure) in step.failures { syncFailures["\(id).history"] = failure }
            guard step.progressed else { break }
            history = .loading(step.kind ?? .nights, reachedBack: step.reachedBack)
            // Nights also move the resting HR baseline of the 30 days after the chunk.
            var days = step.affectedDays
            if step.kind == .nights, let newest = step.affectedDays.max() {
                days.formUnion(LocalDate.range(newest, through: newest.adding(days: 31)))
            }
            do { try await store.recomputeLoads(days: days, engine: engine) } catch { note(error) }
            markForUpload(step.affectedDays)
            await refreshTrends()
        }
        guard !Task.isCancelled else { history = .pending; return false }
        await refresh()
        history = .uploading
        while !Task.isCancelled {
            guard let complete = await uploadPending(limit: 20) else { break }
            if complete {
                history = .complete
                return true
            }
        }
        history = .pending
        return false
    }

    func recomputeAll() async {
        do {
            guard let first = try await store.earliestDataDay() else { return }
            try await store.recomputeLoads(days: Set(LocalDate.range(first, through: today)), engine: engine)
            await refresh()
        } catch {
            note(error)
        }
    }

    func refresh() async {
        let engine = engine
        do {
            dashboard = try await store.dashboard(for: selectedDay, engine: engine)
            activeEnergy = try await store.activities(on: selectedDay)
                .sorted { ($0.ref.source == .otherHealthKit ? 0 : 1) < ($1.ref.source == .otherHealthKit ? 0 : 1) }
                .compactMap(\.activeEnergyKcal).first
            let stored = try await store.dailyLoads()
            dailyStrain = Dictionary(stored.map { ($0.load.day, $0.strain) }, uniquingKeysWith: { _, last in last })
            let calculator = TrainingLoadCalculator(config: engine.settings.load)
            loadSeries = calculator.series(stored.map(\.load), through: today)
            weeklyGoal = calculator.weeklyGoal(loadSeries, today: today)
            workoutPeaks = try await store.workoutPeaks()
            recentNights = engine.resolvedNights(try await store.nights(from: today.adding(days: -62), through: today))
            let vitals = try await store.vitals(from: selectedDay.adding(days: -31), through: selectedDay)
            let trendCalculator = TrendCalculator(schedule: engine.schedule)
            dayVitals = Dictionary(uniqueKeysWithValues: [VitalKind.walkingHeartRate, .heartRateRecovery, .vo2Max].map {
                ($0, trendCalculator.dayValue($0, vitals: vitals, on: selectedDay))
            })
            let firstOfWeek = selectedDay.adding(days: -6)
            let daylight = try await store.daylight(from: firstOfWeek, through: selectedDay)
            let nearbyTrainings = try await store.trainings(from: firstOfWeek.adding(days: -Self.locatingDays),
                                                            through: selectedDay.adding(days: Self.locatingDays))
            daylightWeek = DaylightCalculator().days(endingOn: selectedDay, count: 7, samples: daylight, trainings: nearbyTrainings)
        } catch {
            note(error)
        }
    }

    /// All nights and vitals: only after a sync, a settings change or when Trends opens.
    func refreshTrends() async {
        let engine = engine, today = today
        do {
            let raw = try await store.allNights()
            let vitals = try await store.allVitals()
            // Ten years of nights: resolved and summarised off the main thread.
            trends = await Task.detached(priority: .utility) {
                TrendCalculator(schedule: engine.schedule).summary(nights: engine.resolvedNights(raw), vitals: vitals, today: today)
            }.value
        } catch {
            note(error)
        }
        await refreshTrainings()
        await refreshJournal()
    }

    func refreshTrainings() async {
        do {
            trainings = try await store.allTrainings()
            sportPalette = SportPalette(trainings: trainings)
            await refreshDaylightGoals()
        } catch {
            note(error)
        }
    }

    /// Trainings this many days around a day can lend their location to its trainings without one.
    private static let locatingDays = Int(TrainingLocator.maxDistance / 86_400)

    /// From the first day of last year, the earliest day a goal's previous period can start.
    private func refreshDaylightGoals() async {
        let today = today, trainings = trainings
        let first = LocalDate(year: today.year - 1, month: 1, day: 1)
        do {
            let samples = try await store.daylight(from: first, through: today)
            daylightByDay = await Task.detached(priority: .utility) {
                let days = DaylightCalculator().days(from: first, through: today, samples: samples, trainings: trainings)
                return Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0.minutes) })
            }.value
        } catch {
            note(error)
        }
    }

    /// The daylight goal per day, which the daylight card on Heute shows as its line.
    var dailyDaylightGoal: Goal? {
        goals.active.first { $0.measure == .daylight && $0.period == .day && $0.isValid }
    }

    /// Written only where the user saves it; the app sends it nowhere.
    func trainingExport() async throws -> Data {
        try await store.trainingExport()
    }

    // MARK: Journal

    /// The journal day Heute asks about: the day before the selected one (its tags meet this morning's recovery).
    var journalDay: LocalDate { selectedDay.adding(days: -1) }

    func refreshJournal() async {
        let engine = engine
        do {
            journal = try await store.journal()
            let input = try await store.journalInput(engine: engine)
            journalInsights = await Task.detached(priority: .utility) { engine.journalInsights(input) }.value
        } catch {
            note(error)
        }
    }

    /// Saves a day from the journal sheet: its tags count from now on, unpicked ones as "no".
    func saveJournal(day: LocalDate, tags: Set<String>, rejectedAutoTags: Set<AutoTag>) async {
        let entry = JournalEntry(day: day, tags: tags, confirmed: true, rejectedAutoTags: rejectedAutoTags, modifiedAt: .now)
        await storeJournal(Journal(entries: [entry]))
    }

    func createTag(named name: String) async -> JournalTag {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = journal.catalog.first(where: { $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) { return existing }
        let tag = JournalTag.custom(name: trimmed)
        await storeJournal(Journal(customTags: [tag]))
        return tag
    }

    private func storeJournal(_ change: Journal) async {
        do {
            journal = try await store.merge(journal: change)
            cloudSettings?.push(journal: journal)
        } catch {
            problem = (Problem(error), .main)
        }
        await refreshJournal()
    }

    // MARK: Goals

    func refreshGoals() async {
        do {
            goals = try await store.goals()
        } catch {
            note(error)
        }
    }

    func save(goal: Goal) async {
        var changed = goal
        changed.modifiedAt = .now
        await storeGoals(GoalSet([changed]))
    }

    func delete(goal: Goal) async {
        var deleted = goal
        deleted.isDeleted = true
        deleted.modifiedAt = .now
        await storeGoals(GoalSet([deleted]))
    }

    private func storeGoals(_ change: GoalSet) async {
        do {
            goals = try await store.merge(goals: change)
            cloudSettings?.push(goals: goals)
        } catch {
            problem = (Problem(error), .main)
        }
    }

    // MARK: Heart rate & medication

    var heartRateProfile: HeartRateProfile {
        engine.heartRateProfile(nights: recentNights, asOf: today, workoutPeaks: workoutPeaks)
    }

    var currentPhase: MedicationPhase? { engine.schedule.phase(on: today) }

    var phaseMaxHeartRates: [UUID: MaxHeartRateEstimate] { engine.maxHeartRates(workoutPeaks: workoutPeaks) }

    /// The jump banner: only for today, and not again after "Nein" for a run that had already started.
    var visibleJump: RestingHeartRateJump? {
        guard selectedDay == today, let jump = dashboard?.jump else { return nil }
        if let dismissed = settings.dismissedJumpOn, jump.since <= dismissed { return nil }
        return jump
    }

    func dismissJump() {
        settings.dismissedJumpOn = today
    }

    /// Adds or replaces a phase (matched by id) and recomputes right away. A new phase ends the phase
    /// that was running when it starts.
    func save(phase: MedicationPhase) async {
        let isNew = !settings.metrics.medication.phases.contains { $0.id == phase.id }
        var phases = settings.metrics.medication.phases.filter { $0.id != phase.id }
        if isNew {
            for index in phases.indices where phases[index].start < phase.start && (phases[index].end ?? phase.start) >= phase.start {
                phases[index].end = phase.start.adding(days: -1)
            }
        }
        phases.append(phase)
        settings.metrics.medication.phases = phases.sorted { $0.start < $1.start }
        await metricsChanged()
    }

    func deletePhase(id: UUID) async {
        settings.metrics.medication.phases.removeAll { $0.id == id }
        await metricsChanged()
    }

    func select(day: LocalDate) async {
        selectedDay = min(day, today)
        await refresh()
    }

    // MARK: Dedup overrides

    func split(member: SourceRef, from cluster: WorkoutCluster) async {
        await applyOverride(.detach(member: member, from: cluster.memberRefs.filter { $0 != member }), clusters: [cluster])
    }

    func merge(_ clusters: [WorkoutCluster]) async {
        guard !clusters.isEmpty else { return }
        await applyOverride(.merge(clusters.flatMap(\.memberRefs)), clusters: clusters)
    }

    /// The clusters that come out of an override may start on another member, in another time zone.
    private func applyOverride(_ override: DedupOverride, clusters: [WorkoutCluster]) async {
        let days = clusters.flatMap { cluster in
            [cluster.localDay(fallback: .current)] + cluster.members.map { $0.localDay(fallback: .current) }
        }
        do {
            try await store.addOverride(override)
            cloudSettings?.push(overrides: try await store.loggedOverrides())
            try await store.recomputeLoads(days: Set(days.flatMap { [$0.adding(days: -1), $0, $0.adding(days: 1)] }), engine: engine)
            await refresh()
            await refreshTrainings()
        } catch {
            problem = (Problem(error), .main)
        }
    }

    // MARK: iCloud

    /// Days whose package still has to be (re)uploaded; kept across launches so nothing is lost when
    /// the app stops in the middle of a long upload.
    private var pendingUploadDays: Set<LocalDate> {
        get { Set((defaults.stringArray(forKey: "pendingUploadDays") ?? []).compactMap(LocalDate.init(isoString:))) }
        set { defaults.set(newValue.map(\.description).sorted(), forKey: "pendingUploadDays") }
    }

    private func markForUpload(_ days: Set<LocalDate>) {
        pendingUploadDays = pendingUploadDays.union(days)
    }

    /// Uploads at most `limit` packages, newest first. Returns whether everything is uploaded, nil on failure.
    private func uploadPending(limit: Int) async -> Bool? {
        guard let cloudStore else { return true }
        do {
            let outcome = try await PackageUploader(local: store, remote: cloudStore)
                .upload(changedDays: pendingUploadDays, limit: limit)
            pendingUploadDays = outcome.remainingChanged
            if !outcome.uploaded.isEmpty { lastUpload = (.now, outcome.uploaded.count) }
            syncFailures["icloud"] = nil
            return outcome.isComplete
        } catch {
            syncFailures["icloud"] = Problem(error)
            return nil
        }
    }

    /// Settings changed on this device: share them and recompute.
    func metricsChanged() async {
        guard appliedMetrics != settings.metrics else { return }
        appliedMetrics = settings.metrics
        cloudSettings?.push(metrics: settings.metrics)
        await recomputeAll()
        await refreshTrends()
    }

    private func pullCloudSettings() async {
        guard let cloudSettings else { return }
        var changed = false
        if let remote = cloudSettings.remoteMetrics, remote != settings.metrics {
            settings.metrics = remote
            appliedMetrics = remote
            changed = true
        }
        do {
            if try await store.mergeOverrides(cloudSettings.remoteOverrides) { changed = true }
            cloudSettings.push(overrides: try await store.loggedOverrides())
        } catch {
            note(error)
        }
        var journalChanged = false
        do {
            let merged = try await store.merge(journal: cloudSettings.remoteJournal)
            journalChanged = merged != journal
            journal = merged
            cloudSettings.push(journal: merged)
        } catch {
            note(error)
        }
        do {
            goals = try await store.merge(goals: cloudSettings.remoteGoals ?? GoalSet())
            cloudSettings.push(goals: goals)
        } catch {
            note(error)
        }
        if changed {
            await recomputeAll()
            await refreshTrends()
        } else if journalChanged {
            await refreshJournal()
        }
    }

    func detail(clusterID: String, day: LocalDate) async -> WorkoutDetail? {
        try? await store.workoutDetail(clusterID: clusterID, day: day, engine: engine)
    }

    func clusters(on day: LocalDate) async -> [WorkoutCluster] {
        (try? await store.clusters(around: day, engine: engine)) ?? []
    }

    // MARK: Sources

    func requestHealthAccess() async {
        do {
            try await healthKit?.requestAuthorization()
            healthNeedsAuthorization = await healthKit?.needsAuthorization() ?? false
            // The trainings history waits for access, so a history finished before must run again.
            history = .pending
            await sync()
        } catch {
            problem = (Problem(error), .settings)
        }
    }

    func connectOura() async {
        guard demo == nil else { return }
        ouraAuth = makeOuraAuth()
        do {
            try await ouraAuth?.connect()
            await refreshOuraStatus()
            await sync()
        } catch {
            problem = (Problem(error), .settings)
        }
    }

    func disconnectOura(deleteData: Bool) async {
        do {
            try await ouraAuth?.disconnect()
            if deleteData {
                try await store.deleteAll(of: .ouraAPI)
                await recomputeAll()
                await refreshTrends()
            }
        } catch {
            problem = (Problem(error), .settings)
        }
        await refreshOuraStatus()
    }

    private func refreshOuraStatus() async {
        isOuraConnected = await ouraAuth?.isConnected() ?? false
        ouraTokenExpiry = await ouraAuth?.tokenExpiry()
    }

    private func makeOuraAuth() -> OuraAuthenticator {
        OuraAuthenticator(config: settings.ouraConfig, web: SystemWebAuthenticator(), store: KeychainTokenStore(),
                          http: URLSession.shared, hasher: CryptoKitHasher())
    }
}
