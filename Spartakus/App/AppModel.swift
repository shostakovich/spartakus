import Foundation
import Observation
import SwiftData
import StrainCore

@Observable
@MainActor
final class AppModel {
    let settings: AppSettings
    let store: DataStore
    private let healthKit: HealthKitImporter?
    private var ouraAuth: OuraAuthenticator?
    private let cloudStore = CloudKitPackageStore()
    private let cloudSettings = CloudSettingsSync()

    var selectedDay = LocalDate(.now, in: .current)
    private(set) var dashboard: Dashboard?
    private(set) var activeEnergy: Double?
    private(set) var loadSeries: [TrainingLoadPoint] = []
    private(set) var dailyStrain: [LocalDate: Double] = [:]
    private(set) var weeklyGoal: WeeklyLoadGoal?
    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    private(set) var syncFailures: [String: String] = [:]
    private(set) var isOuraConnected = false
    private(set) var ouraTokenExpiry: Date?
    private(set) var lastUpload: (date: Date, days: Int)?
    var errorMessage: String?

    var isHealthKitAvailable: Bool { healthKit != nil }
    var engine: MetricsEngine { MetricsEngine(settings: settings.metrics) }
    var today: LocalDate { LocalDate(.now, in: .current) }

    init(container: ModelContainer, settings: AppSettings = AppSettings()) {
        self.settings = settings
        store = DataStore(modelContainer: container)
        healthKit = HealthKitImporter.isAvailable ? HealthKitImporter() : nil
        ouraAuth = makeOuraAuth()
    }

    func start() async {
        cloudSettings.start { [weak self] in
            Task { await self?.pullCloudSettings() }
        }
        await pullCloudSettings()
        await refreshOuraStatus()
        await refresh()
        await sync()
    }

    // MARK: Sync

    func sync(full: Bool = false) async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        let isSource = settings.deviceRole == .source
        var importers: [any SourceImporter] = []
        if isSource {
            if let healthKit { importers.append(healthKit) }
            if isOuraConnected, let ouraAuth {
                importers.append(OuraImporter(client: OuraAPIClient(http: URLSession.shared, tokens: ouraAuth)))
            }
        } else {
            importers.append(CloudImporter(remote: cloudStore))
        }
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
            errorMessage = error.localizedDescription
        }
        if isSource { await uploadPackages(changedDays: report.affectedDays.union([today, today.adding(days: -1)]), force: full) }
        await refreshOuraStatus()
        await refresh()
    }

    func recomputeAll() async {
        do {
            guard let first = try await store.earliestDataDay() else { return }
            try await store.recomputeLoads(days: Set(LocalDate.range(first, through: today)), engine: engine)
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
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
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func select(day: LocalDate) async {
        selectedDay = min(day, today)
        await refresh()
    }

    // MARK: Dedup overrides

    func split(member: SourceRef, from cluster: WorkoutCluster) async {
        await applyOverride(.detach(member: member, from: cluster.memberRefs.filter { $0 != member }), day: cluster.localDay(fallback: .current))
    }

    func merge(_ clusters: [WorkoutCluster]) async {
        guard let day = clusters.first?.localDay(fallback: .current) else { return }
        await applyOverride(.merge(clusters.flatMap(\.memberRefs)), day: day)
    }

    private func applyOverride(_ override: DedupOverride, day: LocalDate) async {
        do {
            try await store.addOverride(override)
            cloudSettings.push(overrides: try await store.loggedOverrides())
            try await store.recomputeLoads(days: [day], engine: engine)
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: iCloud

    private func uploadPackages(changedDays: Set<LocalDate>, force: Bool) async {
        do {
            let uploaded = try await PackageUploader(local: store, remote: cloudStore).upload(changedDays: changedDays, force: force)
            lastUpload = (.now, uploaded.count)
            syncFailures["icloud"] = nil
        } catch {
            syncFailures["icloud"] = String(describing: error)
        }
    }

    /// Settings changed on this device: share them and recompute.
    func metricsChanged() async {
        cloudSettings.push(metrics: settings.metrics)
        await recomputeAll()
    }

    private func pullCloudSettings() async {
        var changed = false
        if let remote = cloudSettings.remoteMetrics, remote != settings.metrics {
            settings.metrics = remote
            changed = true
        }
        do {
            if try await store.mergeOverrides(cloudSettings.remoteOverrides) { changed = true }
            cloudSettings.push(overrides: try await store.loggedOverrides())
        } catch {
            errorMessage = error.localizedDescription
        }
        if changed { await recomputeAll() }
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
            await sync()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func connectOura() async {
        ouraAuth = makeOuraAuth()
        do {
            try await ouraAuth?.connect()
            await refreshOuraStatus()
            await sync()
        } catch {
            errorMessage = String(describing: error)
        }
    }

    func disconnectOura(deleteData: Bool) async {
        do {
            try await ouraAuth?.disconnect()
            if deleteData {
                try await store.deleteAll(of: .ouraAPI)
                await recomputeAll()
            }
        } catch {
            errorMessage = error.localizedDescription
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
