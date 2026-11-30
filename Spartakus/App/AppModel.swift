import Foundation
import Observation
import OSLog
import SpartakusStore
import SpartakusCore

@Observable
@MainActor
final class AppModel {
    let settings: AppSettings
    let store: LocalStore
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
    private(set) var dailyExertion: [LocalDate: Double] = [:]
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

    init(store: LocalStore, settings: AppSettings = AppSettings(), demo: DemoData? = nil) {
        self.settings = settings
        self.demo = demo
        appliedMetrics = settings.metrics
        traceLog = settings.defaults.data(forKey: Self.traceLogKey).flatMap { try? JSONDecoder().decode(SyncTraceLog.self, from: $0) } ?? SyncTraceLog()
        lastSync = settings.defaults.object(forKey: Self.lastSyncKey) as? Date
        if settings.defaults.string(forKey: Self.historyCompleteKey) == HistoryBackfill.version { history = .complete }
        self.store = store
        let isLive = demo == nil
        healthKit = isLive && HealthKitImporter.isAvailable
            ? HealthKitImporter(trackStarts: { refs in (try? await store.trackStarts(refs)) ?? [:] })
            : nil
        cloudStore = isLive ? CloudKitPackageStore() : nil
        cloudSettings = isLive ? CloudSettingsSync() : nil
        if isLive { ouraAuth = makeOuraAuth() }
    }

    private var hasStarted = false
    /// Failures no sync clears, e.g. the copy of the old store; shown with the sync's own.
    private var lastingFailures: [String: Problem] = [:]

    /// The database had its first full import in the foreground. Until then a background launch leaves it alone:
    /// a first import doesn't fit into a background run and would start over on every wake. Kept across launches.
    private var isStoreReady: Bool {
        get { demo != nil || defaults.bool(forKey: Self.storeReadyKey) }
        set { defaults.set(newValue, forKey: Self.storeReadyKey) }
    }
    private static let storeReadyKey = "storeReady.sqlite"
    private static let pendingRecomputeKey = "pendingRecomputeDays"
    private static let recomputeAllKey = "recomputeAllPending"
    /// What the app remembers about the database; it goes when the database is replaced.
    static let databaseKeys = [historyCompleteKey, storeReadyKey, pendingRecomputeKey, recomputeAllKey]

    /// Copies the journal, goals and overrides from the SwiftData store of older versions, once, in
    /// the foreground. A failure leaves the old store where it is and tries again on the next start; the journal,
    /// goals and overrides also come from iCloud meanwhile.
    private func migrateLegacyStore() async {
        guard demo == nil, LegacyStore.exists else { return }
        do {
            try await LegacyStore.migrate(into: store)
            lastingFailures["migration"] = nil
        } catch {
            lastingFailures["migration"] = Problem(error)
        }
        syncFailures.merge(lastingFailures) { _, lasting in lasting }
    }

    func start() async {
        #if DEBUG
        if demo != nil, ProcessInfo.processInfo.arguments.contains("--legacy-store-check") { print(await LegacyStore.selfCheck()) }
        #endif
        await migrateLegacyStore()
        await prepare()
        await refresh()
        // Stores from before medication phases, the journal or a newer training version lack derived values; one
        // full pass fills them in. Settings changed in the background left the same pass for now.
        let isMissingDerivedMetrics = (try? await store.hasDerivedMetrics()) == false
        if recomputeAllPending || isMissingDerivedMetrics { await recomputeAll() }
        await refreshJournal()
        await refreshGoals()
        // The sport colours on Heute need the trainings before the first sync ends.
        await refreshTrainings()
        staleScreen = false
        staleTrainings = false
        staleJournal = false
        await sync(trigger: "start")
        // The main source imported: Health on a source, iCloud on a receiver. Oura failing (an expired connection) or
        // the upload failing (no iCloud) must not keep the background idle.
        if syncFailures[isSource ? "healthkit" : "icloud"] == nil { isStoreReady = true }
        // Coming to the foreground during the start (it does at launch) must not start a second sync.
        hasStarted = true
        if let invented = DemoMode.problem {
            problem = (invented, DemoMode.problemInSettings ? .settings : .main)
            syncFailures["icloud"] = invented
        }
    }

    /// The last sync is older than this when the app comes back: sync again.
    private static let activeSyncAge: TimeInterval = 10 * 60

    /// The app came to the foreground: shows what background runs changed, and syncs when the last sync is a while ago.
    func becameActive() async {
        guard hasStarted else { return }
        if recomputeAllPending { await recomputeAll() } else { await recomputePending() }
        await refreshStale()
        if syncWanted || lastSync.map({ Date.now.timeIntervalSince($0) > Self.activeSyncAge }) ?? true { await sync(trigger: "active") }
    }

    // MARK: Stale views

    /// Changed by a run nobody saw (in the background); refreshed when the app is active again.
    private var staleScreen = false
    private var staleTrainings = false
    private var staleJournal = false
    /// Computed when Trends shows (`ensureTrends`), not after every sync.
    private(set) var trendsAreStale = true

    /// The data behind trainings, the journal analysis and trends changed.
    private func historyChanged() {
        staleTrainings = true
        staleJournal = true
        trendsAreStale = true
    }

    /// Refreshes what is stale, unless the app is in the background, where nobody would see it.
    /// `journal`: false leaves the journal analysis (the whole history) for later, e.g. between history chunks.
    private func refreshStale(slot: TraceSlot = .regular, journal: Bool = true) async {
        guard !AppState.isInBackground else { return }
        if staleScreen {
            staleScreen = false
            await measure("screen", in: slot) { await refresh() }
        }
        if staleTrainings {
            staleTrainings = false
            await measure("trainings", in: slot) { await refreshTrainings() }
        }
        if journal, staleJournal {
            staleJournal = false
            await measure("journal", in: slot) { await refreshJournal() }
        }
    }

    /// For Trends: computes the summary when the data changed since the last time.
    func ensureTrends() async {
        guard trendsAreStale else { return }
        trendsAreStale = false
        await refreshTrends()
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
            await healthKit.observeChanges { [weak self] isWorkout in
                await self?.backgroundSync(reason: isWorkout ? "health.workout" : "health")
            }
        }
        if settings.deviceRole == .receiver, let cloudStore {
            do { try await cloudStore.subscribeToChanges() } catch { syncFailures["push"] = Problem(error) }
        }
    }

    // MARK: Sync

    /// Older heart rate, nights and trainings and the rest of the iCloud upload, after the regular sync.
    enum HistoryState: Equatable {
        case pending
        case loading(HistoryBackfill.Kind, reachedBack: LocalDate?)
        case uploading
        case complete
    }

    /// Kept across launches (with the backfill passes it was reached with), so a background launch knows the
    /// history is done; a new backfill pass in an update starts it again.
    private(set) var history: HistoryState = .pending {
        didSet {
            guard (oldValue == .complete) != (history == .complete) else { return }
            defaults.set(history == .complete ? HistoryBackfill.version : nil, forKey: Self.historyCompleteKey)
        }
    }
    /// Per database: the SQLite store starts with an empty history.
    private static let historyCompleteKey = "historyComplete.sqlite"
    private var historyTask: Task<Bool, Never>?

    private var isSource: Bool { demo == nil && settings.deviceRole == .source }

    /// How one regular pass runs.
    private struct SyncRun {
        var full = false
        /// No screen: nothing is refreshed for it, and Oura and the upload are throttled.
        var inBackground = false
        /// Woken by Health, also while the app is open: Health is read, Oura isn't, and the upload is throttled
        /// unless the import brought a new or changed workout.
        var fromHealth = false
    }

    /// In the background Oura is asked at most this often; it revises its days slowly.
    private static let backgroundOuraInterval: TimeInterval = 2 * 3600
    /// In the background day packages go up at most this often, except after a workout.
    private static let backgroundUploadInterval: TimeInterval = 30 * 60
    /// Health wakes the app for every changed type, also while it is used; most wakes carry nothing new.
    private static let wakeThrottle: [String: TimeInterval] = ["health": 15 * 60, "health.workout": 60]

    /// Kept across launches: a background launch must know when it last synced.
    private func stored(_ key: String) -> Date? { defaults.object(forKey: key) as? Date }
    private var lastOuraSync: Date? {
        get { stored("lastOuraSync") }
        set { defaults.set(newValue, forKey: "lastOuraSync") }
    }
    private var lastUploadAt: Date? {
        get { stored("lastUploadAt") }
        set { defaults.set(newValue, forKey: "lastUploadAt") }
    }
    /// A wake that was skipped (throttle, locked iPhone) may have carried something new, e.g. the morning's HRV:
    /// the next time the app is active it syncs even if the last sync is recent. Kept across launches.
    private var syncWanted: Bool {
        get { defaults.bool(forKey: "syncWanted") }
        set { defaults.set(newValue, forKey: "syncWanted") }
    }
    /// Settings that came from another device while the app was in the background; recomputed when it is active.
    private var recomputeAllPending: Bool {
        get { defaults.bool(forKey: Self.recomputeAllKey) }
        set { defaults.set(newValue, forKey: Self.recomputeAllKey) }
    }

    private func importers(for run: SyncRun) -> [any SourceImporter] {
        if let demo { return DemoMode.isEmpty ? [] : [DemoImporter(data: demo)] }
        guard isSource else { return cloudStore.map { [CloudImporter(remote: $0)] } ?? [] }
        var importers: [any SourceImporter] = []
        if let healthKit { importers.append(healthKit) }
        // Health wakes say nothing about Oura; it comes with starts, pulls, the button and background refresh.
        let ouraIsDue = !run.fromHealth
            && (!run.inBackground || lastOuraSync.map { Date.now.timeIntervalSince($0) >= Self.backgroundOuraInterval } ?? true)
        if isOuraConnected, let ouraAuth, ouraIsDue {
            importers.append(OuraImporter(client: OuraAPIClient(http: URLSession.shared, tokens: ouraAuth)))
        }
        return importers
    }

    /// Stage 1 (what Heute needs) right away, then stage 2 (history) continues while the app is open.
    /// `trigger` names the run in the protocol (`start`, `active`, `pull`, `button`).
    func sync(full: Bool = false, trigger: String = "button") async {
        guard !isSyncing else { return }
        await stopHistoryWork()
        isSyncing = true
        let trace = beginTrace(full ? "full" : trigger)
        let run = SyncRun(full: full, inBackground: AppState.isInBackground)
        await BackgroundTime.extend("sync") { await self.syncRecent(run) }
        await syncAgainIfRequested(run)
        endTrace(trace)
        isSyncing = false
        startHistoryWork()
    }

    /// A push that arrived during a sync: one more regular pass afterwards.
    private var syncRequested = false

    private func syncAgainIfRequested(_ run: SyncRun) async {
        var again = run
        again.full = false
        while syncRequested {
            syncRequested = false
            await syncRecent(again)
        }
    }

    /// Stage 1 only: from HealthKit background delivery (`health`, `health.workout`), CloudKit push and background
    /// refresh. Never starts the history: that runs while the app is open or in the processing task on power.
    func backgroundSync(reason: String) async {
        let trace = isSyncing ? nil : beginTrace(reason)
        guard isStoreReady else {
            count(1, "storeNotReady")
            syncWanted = true
            skipTrace(trace)
            return
        }
        // Health can't be read while the iPhone is locked; a run would fail and then recompute and upload for nothing.
        if isSource, !AppState.isProtectedDataAvailable {
            count(1, "locked")
            syncWanted = true
            skipTrace(trace)
            return
        }
        await measure("prepare") { await prepare() }
        // Health calls its observers when they are registered: while the app starts in the foreground, the start's
        // own sync covers what they report.
        if reason.hasPrefix("health"), !hasStarted, !AppState.isInBackground {
            syncWanted = true
            skipTrace(trace)
            return
        }
        if let wait = Self.wakeThrottle[reason], let lastSync, Date.now.timeIntervalSince(lastSync) < wait {
            syncWanted = true
            skipTrace(trace)
            return
        }
        guard !isSyncing else {
            // Health changes are picked up by the anchors on the next run anyway; a push may have no next trigger.
            if reason == "push" { syncRequested = true }
            skipTrace(trace)
            return
        }
        isSyncing = true
        let run = SyncRun(inBackground: AppState.isInBackground, fromHealth: reason.hasPrefix("health"))
        await BackgroundTime.extend("sync.\(reason)") {
            await self.syncRecent(run)
            await self.syncAgainIfRequested(run)
        }
        endTrace(trace)
        isSyncing = false
        if !run.inBackground { startHistoryWork() }
        BackgroundScheduler.schedule(historyPending: history != .complete)
    }

    /// Stage 1 and 2 in a background processing task. Returns true when the history is complete.
    func backgroundHistory() async -> Bool {
        guard isStoreReady else { return false }
        let trace = beginTrace("history.task")
        await measure("prepare") { await prepare() }
        await stopHistoryWork()
        // A locked iPhone can't read Health, which is how the night usually finds it; what needs no Health goes on.
        if isSource, !AppState.isProtectedDataAvailable {
            count(1, "locked")
            await recomputePending()
            let uploaded = await uploadRemaining(slot: .regular)
            endTrace(trace)
            return uploaded && history == .complete
        }
        if !isSyncing {
            isSyncing = true
            await syncRecent(SyncRun(inBackground: AppState.isInBackground))
            isSyncing = false
        }
        // On power: the days background runs left for later.
        await recomputePending()
        endTrace(trace)
        return await runHistoryWork()
    }

    // MARK: Protocol

    /// A regular sync and the history work can run at the same time; each has its own run.
    enum TraceSlot { case regular, history }

    private static let traceLogKey = "syncTraceLog"
    private(set) var traceLog: SyncTraceLog
    private var traces: [TraceSlot: SyncTrace] = [:]
    private let signposter = OSSignposter(subsystem: "de.rocu.spartakus", category: "sync")

    /// Starts a run in `slot` unless one is running there. Returns its id for `endTrace`, nil when it joined one.
    private func beginTrace(_ trigger: String, _ slot: TraceSlot = .regular) -> UUID? {
        guard traces[slot] == nil else { return nil }
        let trace = SyncTrace(trigger: trigger, started: .now, inBackground: AppState.isInBackground)
        traces[slot] = trace
        return trace.id
    }

    /// Ends and stores the run `id`; does nothing for nil or another run.
    private func endTrace(_ id: UUID?, _ slot: TraceSlot = .regular) {
        guard let id, var trace = traces[slot], trace.id == id else { return }
        traces[slot] = nil
        trace.seconds = Date.now.timeIntervalSince(trace.started)
        traceLog.append(trace)
        defaults.set(try? JSONEncoder().encode(traceLog), forKey: Self.traceLogKey)
    }

    /// A wake that did nothing because of the throttle or a running sync; kept so the wakes per day show.
    private func skipTrace(_ id: UUID?) {
        count(1, "skipped")
        endTrace(id)
    }

    /// Runs `work` as a phase of the run in `slot`, also as a signpost interval for Instruments.
    private func measure<T>(_ phase: String, in slot: TraceSlot = .regular, _ work: () async throws -> T) async rethrows -> T {
        let interval = signposter.beginInterval("sync", id: signposter.makeSignpostID(), "\(phase, privacy: .public)")
        let start = ContinuousClock.now
        defer {
            traces[slot]?.add(phase: phase, seconds: SyncTrace.seconds(ContinuousClock.now - start))
            signposter.endInterval("sync", interval)
        }
        return try await work()
    }

    private func count(_ value: Int, _ key: String, in slot: TraceSlot = .regular) {
        traces[slot]?.add(value, to: key)
    }

    /// Heart rate inside the last trainings per source; nil without Health.
    func heartRateResolution() async throws -> [HeartRateResolution]? {
        try await healthKit?.heartRateResolution()
    }

    func storeStatistics() async throws -> StoreStatistics {
        try await store.statistics()
    }

    private func note(_ error: any Error) {
        syncFailures["local"] = Problem(error)
    }

    /// Regular import, recompute, refresh what is on screen; only then the upload of the recently changed days.
    private func syncRecent(_ run: SyncRun) async {
        let importers = importers(for: run)
        guard !importers.isEmpty else { return }

        let report = await SyncCoordinator(importers: importers, store: store).sync(fullResync: run.full)
        traces[.regular]?.add(report)
        syncFailures = report.failures.merging(lastingFailures) { _, lasting in lasting }
        if report.failures.isEmpty { syncWanted = false }
        lastSync = .now
        defaults.set(lastSync, forKey: Self.lastSyncKey)
        if importers.contains(where: { $0.id == "oura" }), report.failures["oura"] == nil { lastOuraSync = .now }
        do {
            var days = report.affectedDays.union([today, today.adding(days: -1)])
            if run.full, let first = try await store.earliestDataDay() {
                days.formUnion(LocalDate.range(first, through: today))
            }
            count(days.count, "days.recomputed")
            try await measure("recompute") { try await recompute(days, deferMoved: run.inBackground) }
        } catch {
            note(error)
        }
        if run.full || !report.affectedDays.isEmpty || !report.vitalDays.isEmpty { historyChanged() }
        staleScreen = true
        await refreshOuraStatus()
        await refreshStale()
        if run.full { history = .pending }
        if isSource {
            if run.full { try? await store.resetUploadedHashes() }
            markForUpload(report.affectedDays.union(report.vitalDays).union([today, today.adding(days: -1)]))
            let throttled = run.inBackground || run.fromHealth
            let newWorkout = report.changedWorkouts > 0
            let uploadIsDue = !throttled || newWorkout
                || lastUploadAt.map { Date.now.timeIntervalSince($0) >= Self.backgroundUploadInterval } ?? true
            if uploadIsDue {
                if await uploadPending(limit: 30) != true, history == .complete { history = .pending }
            } else {
                count(1, "upload.deferred")
            }
        }
    }

    private static let lastSyncKey = "lastSync"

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

    /// The history passes chunk by chunk (each recomputed and visible right away: recent heart rate, nights,
    /// trainings, the rest of the heart rate), then the remaining day packages in portions. Stops between steps when cancelled; the next run continues there.
    private func runHistoryWork() async -> Bool {
        guard isSource else { return true }
        let run = beginTrace("history", .history)
        defer { endTrace(run, .history) }
        // The history is all of the source's past: Oura is never left out here.
        let coordinator = SyncCoordinator(importers: importers(for: SyncRun()), store: store)
        history = .loading(HistoryBackfill.all[0].kind, reachedBack: nil)
        while !Task.isCancelled {
            let step = await measure("backfill", in: .history) { await coordinator.backfillStep() }
            for (id, failure) in step.failures { syncFailures["\(id).history"] = failure }
            guard step.progressed else { break }
            count(1, "chunks.\(step.kind?.rawValue ?? "")", in: .history)
            history = .loading(step.kind ?? HistoryBackfill.all[0].kind, reachedBack: step.reachedBack)
            // Nights also move the resting HR baseline of the 30 days after the chunk.
            var days = step.affectedDays
            if step.kind == .nights, let newest = step.affectedDays.max() {
                days.formUnion(LocalDate.range(newest, through: newest.adding(days: 31)))
            }
            count(days.count, "days.recomputed", in: .history)
            do {
                // The history runs in the foreground or on power, where the days a new peak moves can follow at once.
                try await measure("recompute", in: .history) { try await recompute(days, deferMoved: false, slot: .history) }
            } catch {
                note(error)
            }
            markForUpload(step.affectedDays)
            // The trainings show each chunk as it arrives; the journal analysis runs once at the end.
            historyChanged()
            await refreshStale(slot: .history, journal: false)
        }
        guard !Task.isCancelled else { history = .pending; return false }
        staleScreen = true
        await refreshStale(slot: .history)
        history = .uploading
        if await uploadRemaining(slot: .history) {
            history = .complete
            return true
        }
        history = .pending
        return false
    }

    /// Uploads what is left a portion at a time, until done, failed or cancelled. True when everything is up.
    private func uploadRemaining(slot: TraceSlot) async -> Bool {
        while !Task.isCancelled {
            guard let complete = await uploadPending(limit: 20, slot: slot) else { return false }
            if complete { return true }
        }
        return false
    }

    /// Days a changed peak moved the max heart rate of (DECISIONS.md, 8), waiting for the foreground or power;
    /// kept across launches.
    private var pendingRecomputeDays: Set<LocalDate> {
        get { Set((defaults.stringArray(forKey: Self.pendingRecomputeKey) ?? []).compactMap(LocalDate.init(isoString:))) }
        set { defaults.set(newValue.map(\.description).sorted(), forKey: Self.pendingRecomputeKey) }
    }

    /// Recomputes `days`, then the days whose max heart rate their new peaks moved (also among `days`): right away,
    /// or with `deferMoved` (a background run on battery) when the app is next in the foreground. Moved days don't
    /// move peaks again.
    private func recompute(_ days: Set<LocalDate>, deferMoved: Bool, slot: TraceSlot = .regular) async throws {
        let moved = try await store.recomputeLoads(days: days, engine: engine)
        count(moved.count, "days.maxHeartRate", in: slot)
        guard !moved.isEmpty else { return }
        historyChanged()
        if deferMoved {
            pendingRecomputeDays = pendingRecomputeDays.union(moved)
        } else {
            // Days another run defers meanwhile stay pending.
            let pending = pendingRecomputeDays
            try await store.recomputeLoads(days: moved.union(pending), engine: engine)
            pendingRecomputeDays = pendingRecomputeDays.subtracting(pending)
        }
    }

    /// Catches up on days left by background runs.
    private func recomputePending() async {
        let pending = pendingRecomputeDays
        guard !pending.isEmpty else { return }
        do {
            try await recompute(pending, deferMoved: false)
            pendingRecomputeDays = pendingRecomputeDays.subtracting(pending)
            historyChanged()
        } catch {
            note(error)
        }
    }

    /// Every day again. The flag stays set until the pass is done, so a run the app was stopped in starts over.
    func recomputeAll() async {
        do {
            recomputeAllPending = true
            guard let first = try await store.earliestDataDay() else {
                recomputeAllPending = false
                return
            }
            let pending = pendingRecomputeDays
            try await recompute(Set(LocalDate.range(first, through: today)), deferMoved: false)
            pendingRecomputeDays = pendingRecomputeDays.subtracting(pending)
            recomputeAllPending = false
            historyChanged()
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
            dailyExertion = Dictionary(stored.map { ($0.load.day, $0.exertion) }, uniquingKeysWith: { _, last in last })
            let calculator = TrainingLoadCalculator(config: engine.settings.load)
            loadSeries = calculator.series(stored.map(\.load), through: today)
            weeklyGoal = calculator.weeklyGoal(loadSeries, today: today, course: engine.settings.course)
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

    /// All nights and vitals: only when Trends shows and the data changed (`ensureTrends`).
    private func refreshTrends() async {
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
            let input = try await store.journalInput()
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

    var phaseMaxHeartRates: [UUID: MaxHeartRateEstimate] { engine.maxHeartRates(workoutPeaks: workoutPeaks, today: today) }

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
            try await recompute(Set(days.flatMap { [$0.adding(days: -1), $0, $0.adding(days: 1)] }), deferMoved: false)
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

    /// Uploads at most `limit` packages, newest first, and a few tracks. Returns whether everything is uploaded,
    /// nil on failure.
    private func uploadPending(limit: Int, slot: TraceSlot = .regular) async -> Bool? {
        guard let cloudStore else { return true }
        do {
            let changed = pendingUploadDays
            let uploader = PackageUploader(local: store, remote: cloudStore)
            let (outcome, tracks) = try await measure("upload", in: slot) {
                try? await cloudStore.markOldZone()
                return (try await uploader.upload(changedDays: changed, limit: limit), try await uploader.uploadTracks(limit: limit / 2))
            }
            count(tracks, "tracks.uploaded", in: slot)
            count(outcome.built, "packages.built", in: slot)
            count(outcome.uploaded.count, "packages.uploaded", in: slot)
            count(outcome.uploadedBytes, "bytes", in: slot)
            // Days marked while the upload ran stay marked.
            pendingUploadDays = pendingUploadDays.subtracting(changed).union(outcome.remainingChanged)
            if !outcome.uploaded.isEmpty { lastUpload = (.now, outcome.uploaded.count) }
            lastUploadAt = .now
            syncFailures["icloud"] = nil
            // Tracks left over keep the history open, so the next portion takes them along.
            return outcome.isComplete && tracks < limit / 2
        } catch {
            syncFailures["icloud"] = Problem(error)
            return nil
        }
    }

    /// The course only scales the target and the weekly load target: share it and refresh, nothing to recompute.
    func set(course: Course) async {
        guard settings.metrics.course != course else { return }
        settings.metrics.course = course
        appliedMetrics.course = course
        cloudSettings?.push(metrics: settings.metrics)
        await refresh()
    }

    /// Settings changed on this device: share them and recompute.
    func metricsChanged() async {
        guard appliedMetrics != settings.metrics else { return }
        appliedMetrics = settings.metrics
        cloudSettings?.push(metrics: settings.metrics)
        await recomputeAll()
        await refreshStale()
    }

    private func pullCloudSettings() async {
        guard let cloudSettings else { return }
        var changed = false, courseChanged = false
        if let remote = cloudSettings.remoteMetrics, remote != settings.metrics {
            var sameCourse = remote
            sameCourse.course = appliedMetrics.course
            changed = sameCourse != appliedMetrics
            courseChanged = !changed
            settings.metrics = remote
            appliedMetrics = remote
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
            // A background launch reads the settings before anything else; recomputing every day there would
            // cost more than the whole sync. The flag survives the app being stopped.
            if AppState.isInBackground {
                recomputeAllPending = true
            } else {
                await recomputeAll()
            }
            historyChanged()
            await refreshStale()
        } else if journalChanged {
            staleJournal = true
            await refreshStale()
        }
        if courseChanged && !changed {
            staleScreen = true
            await refreshStale()
        }
    }

    /// The track of a training: from the first member that has one, on a receiver fetched from iCloud once.
    func track(of cluster: WorkoutCluster) async -> WorkoutTrack? {
        for member in cluster.members where member.hasRoute == true {
            if let stored = try? await store.track(of: member.ref) { return stored }
            if settings.deviceRole == .receiver, let cloudStore, let fetched = try? await cloudStore.track(of: member.ref) {
                try? await store.save(fetched: fetched)
                return fetched
            }
        }
        return nil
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
                markForUpload(try await store.deleteAll(of: .ouraAPI))
                await recomputeAll()
                await refreshStale()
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
