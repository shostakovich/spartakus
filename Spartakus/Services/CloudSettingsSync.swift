import Foundation
import StrainCore

/// Small shared state over iCloud key-value storage: the metrics settings (last writer wins) and the log
/// of manual merge/split overrides (merged by id on every device).
@MainActor
final class CloudSettingsSync {
    private let store = NSUbiquitousKeyValueStore.default
    private let metricsKey = "metrics"
    private let overridesKey = "overrides"
    private var observer: (any NSObjectProtocol)?

    func start(onExternalChange: @escaping @MainActor () -> Void) {
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { _ in
            MainActor.assumeIsolated { onExternalChange() }
        }
        store.synchronize()
    }

    var remoteMetrics: MetricsSettings? {
        store.data(forKey: metricsKey).flatMap { try? JSONDecoder().decode(MetricsSettings.self, from: $0) }
    }

    func push(metrics: MetricsSettings) {
        guard let data = try? JSONEncoder().encode(metrics), data != store.data(forKey: metricsKey) else { return }
        store.set(data, forKey: metricsKey)
    }

    var remoteOverrides: [LoggedOverride] {
        store.data(forKey: overridesKey).flatMap { try? JSONDecoder().decode([LoggedOverride].self, from: $0) } ?? []
    }

    func push(overrides local: [LoggedOverride]) {
        let merged = OverrideLog.merge(local, remoteOverrides)
        guard let data = try? JSONEncoder().encode(merged), data != store.data(forKey: overridesKey) else { return }
        store.set(data, forKey: overridesKey)
    }
}
