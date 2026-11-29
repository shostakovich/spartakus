import Foundation

/// What one sync run did and how long each part took, for the protocol under Synchronisierung. Measured on the
/// device, so it shows where time and battery go in real use.
public struct SyncTrace: Codable, Sendable, Hashable, Identifiable {
    public struct Phase: Codable, Sendable, Hashable {
        public var name: String
        public var seconds: Double

        public init(name: String, seconds: Double) {
            self.name = name
            self.seconds = seconds
        }
    }

    public var id: UUID
    /// Why the run started: `start`, `pull`, `button`, `full`, `health`, `push`, `refresh`, `history`.
    public var trigger: String
    public var started: Date
    /// The app was in the background when the run started (no screen to refresh).
    public var inBackground: Bool
    public var seconds: Double = 0
    /// In the order they ran; a phase that ran twice is added up.
    public var phases: [Phase] = []
    /// What was moved, e.g. `records.healthkit`, `deleted.healthkit`, `days.recomputed`, `packages.uploaded`, `bytes`.
    public var counts: [String: Int] = [:]
    /// Sources that failed, by id.
    public var failures: [String] = []

    public init(id: UUID = UUID(), trigger: String, started: Date, inBackground: Bool) {
        self.id = id
        self.trigger = trigger
        self.started = started
        self.inBackground = inBackground
    }

    public mutating func add(phase name: String, seconds: Double) {
        if let index = phases.firstIndex(where: { $0.name == name }) {
            phases[index].seconds += seconds
        } else {
            phases.append(Phase(name: name, seconds: seconds))
        }
    }

    public mutating func add(_ count: Int, to key: String) {
        guard count != 0 else { return }
        counts[key, default: 0] += count
    }

    /// Adds what a sync report says: reading and storing per importer, records, deletions, failures.
    public mutating func add(_ report: SyncReport) {
        for (importer, seconds) in report.importSeconds.sorted(by: { $0.key < $1.key }) {
            add(phase: "read.\(importer)", seconds: seconds)
        }
        for (importer, seconds) in report.storeSeconds.sorted(by: { $0.key < $1.key }) {
            add(phase: "store.\(importer)", seconds: seconds)
        }
        for (importer, count) in report.recordCounts { add(count, to: "records.\(importer)") }
        for (importer, count) in report.deletionCounts { add(count, to: "deleted.\(importer)") }
        failures += report.failures.keys.sorted()
    }

    public static func seconds(_ duration: Duration) -> Double {
        SyncCoordinator.seconds(duration)
    }

    /// The phase that took longest, for the one-line summary.
    public var slowestPhase: Phase? { phases.max { $0.seconds < $1.seconds } }
}

/// The last runs, newest first.
public struct SyncTraceLog: Codable, Sendable, Hashable {
    public static let capacity = 50
    public private(set) var runs: [SyncTrace]

    public init(runs: [SyncTrace] = []) {
        self.runs = Array(runs.prefix(Self.capacity))
    }

    public mutating func append(_ trace: SyncTrace) {
        runs.insert(trace, at: 0)
        if runs.count > Self.capacity { runs.removeLast(runs.count - Self.capacity) }
    }

    /// Runs that started at or after `date`; runs per day are what matters for battery.
    public func runs(since date: Date) -> [SyncTrace] {
        runs.filter { $0.started >= date }
    }
}
