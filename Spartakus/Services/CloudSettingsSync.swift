import Foundation
import SpartakusCore

/// Small shared state over iCloud key-value storage: the metrics settings (last writer wins), the log
/// of manual merge/split overrides (merged by id on every device), the journal (merged per day,
/// DECISIONS.md, 3) and the goals (merged by id the same way).
@MainActor
final class CloudSettingsSync {
    private let store = NSUbiquitousKeyValueStore.default
    private let metricsKey = "metrics"
    private let overridesKey = "overrides"
    private let journalKey = "journal"
    private let goalsKey = "goals"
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

    var remoteJournal: Journal {
        store.data(forKey: journalKey).flatMap { try? Self.decoder.decode(Journal.self, from: $0) } ?? Journal()
    }

    /// Writes the merge of `local` and what is already there, so a concurrent edit from another device survives.
    func push(journal local: Journal) {
        let merged = Journal.merge(local, remoteJournal)
        guard let data = try? Self.encoder.encode(merged), data != store.data(forKey: journalKey) else { return }
        store.set(data, forKey: journalKey)
    }

    /// Nil when the stored goals can't be read; they are then left alone.
    var remoteGoals: GoalSet? {
        GoalSet.stored(store.data(forKey: goalsKey), decoder: Self.decoder)
    }

    func push(goals local: GoalSet) {
        guard let remote = remoteGoals else { return }
        let merged = GoalSet.merge(local, remote)
        guard let data = try? Self.encoder.encode(merged), data != store.data(forKey: goalsKey) else { return }
        store.set(data, forKey: goalsKey)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()
}
