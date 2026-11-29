import Foundation

public enum DedupOverride: Codable, Hashable, Sendable {
    /// Remove `member` from the cluster it shared with `others`; it may never merge with any of them again.
    case detach(member: SourceRef, from: [SourceRef])
    /// Force these records into one workout.
    case merge([SourceRef])
}

public struct WorkoutCluster: Identifiable, Hashable, Sendable {
    public let primary: Workout
    public let members: [Workout]
    public let isManual: Bool

    public var id: String { primary.ref.description }
    public var secondary: [Workout] { Array(members.dropFirst()) }
    public var sources: [DataSource] { members.map(\.source) }
    public var memberRefs: [SourceRef] { members.map(\.ref) }

    /// Spans all members, so a late-started recording on the primary device doesn't cut the workout short.
    public var start: Date { members.map(\.start).min()! }
    public var end: Date { members.map(\.end).max()! }
    public var interval: DateInterval { DateInterval(start: start, end: end) }
    public var duration: TimeInterval { end.timeIntervalSince(start) }

    public func localDay(fallback: TimeZone) -> LocalDate {
        let zone = primary.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? fallback
        return LocalDate(start, in: zone)
    }
}

public struct WorkoutDedupConfig: Codable, Sendable, Hashable {
    public var minimumOverlapRatio: Double
    public var endpointTolerance: TimeInterval
    /// Share of the shorter workout that must lie inside the longer one (same category only).
    public var minimumContainedRatio: Double
    public var priority: SourcePriority

    public init(minimumOverlapRatio: Double = 0.5, endpointTolerance: TimeInterval = 300, minimumContainedRatio: Double = 0.8,
                priority: SourcePriority = .defaultWorkouts) {
        self.minimumOverlapRatio = minimumOverlapRatio
        self.endpointTolerance = endpointTolerance
        self.minimumContainedRatio = minimumContainedRatio
        self.priority = priority
    }
}

public struct WorkoutDeduplicator: Sendable {
    public var config: WorkoutDedupConfig

    public init(config: WorkoutDedupConfig = .init()) {
        self.config = config
    }

    public func deduplicate(_ workouts: [Workout], overrides: [DedupOverride] = []) -> [WorkoutCluster] {
        let unique = uniqueByRef(workouts)
        let byRef = Dictionary(uniqueKeysWithValues: unique.map { ($0.ref, $0) })
        let resolved = ResolvedOverrides(overrides)

        var clusters: [Builder] = []
        var assigned = Set<SourceRef>()

        for group in resolved.groups {
            let members = group.compactMap { byRef[$0] }.sorted(by: priorityOrder)
            guard !members.isEmpty else { continue }
            clusters.append(Builder(members: members, isManual: true))
            assigned.formUnion(members.map(\.ref))
        }

        for workout in unique.sorted(by: priorityOrder) where !assigned.contains(workout.ref) {
            var best: (index: Int, ratio: Double)?
            for (index, cluster) in clusters.enumerated() where canJoin(workout, cluster, resolved) {
                let ratio = overlapRatio(cluster.primary, workout)
                if best == nil || ratio > best!.ratio { best = (index, ratio) }
            }
            if let best {
                clusters[best.index].members.append(workout)
                clusters[best.index].members.sort(by: priorityOrder)
            } else {
                clusters.append(Builder(members: [workout], isManual: false))
            }
            assigned.insert(workout.ref)
        }

        return clusters
            .map { WorkoutCluster(primary: $0.members[0], members: $0.members, isManual: $0.isManual) }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    public func isDuplicate(_ a: Workout, _ b: Workout) -> Bool {
        let overlap = overlapDuration(a, b)
        guard overlap > 0, a.category.isCompatible(with: b.category) else { return false }
        return endpointsMatch(a, b) || overlapRatio(a, b) >= config.minimumOverlapRatio || isContained(a, b, overlap: overlap)
    }

    private func endpointsMatch(_ a: Workout, _ b: Workout) -> Bool {
        abs(a.start.timeIntervalSince(b.start)) <= config.endpointTolerance
            && abs(a.end.timeIntervalSince(b.end)) <= config.endpointTolerance
    }

    /// A recording started late or stopped early: the same activity, mostly inside the other one.
    /// Requires the exact same category, so a short walk detected during a ride never merges.
    private func isContained(_ a: Workout, _ b: Workout, overlap: TimeInterval) -> Bool {
        let shorter = min(a.duration, b.duration)
        return a.category == b.category && a.category != .other && shorter > 0
            && overlap / shorter >= config.minimumContainedRatio
    }

    private struct Builder {
        var members: [Workout]
        let isManual: Bool
        var primary: Workout { members[0] }
    }

    private func canJoin(_ workout: Workout, _ cluster: Builder, _ overrides: ResolvedOverrides) -> Bool {
        guard !cluster.members.contains(where: { overrides.areApart(workout.ref, $0.ref) }) else { return false }
        return isDuplicate(cluster.primary, workout)
    }

    private func overlapDuration(_ a: Workout, _ b: Workout) -> TimeInterval {
        max(0, min(a.end, b.end).timeIntervalSince(max(a.start, b.start)))
    }

    private func overlapRatio(_ a: Workout, _ b: Workout) -> Double {
        let union = max(a.end, b.end).timeIntervalSince(min(a.start, b.start))
        guard union > 0 else { return a.start == b.start ? 1 : 0 }
        return overlapDuration(a, b) / union
    }

    private func priorityOrder(_ a: Workout, _ b: Workout) -> Bool {
        let rankA = config.priority.rank(of: a.source), rankB = config.priority.rank(of: b.source)
        if rankA != rankB { return rankA < rankB }
        if a.start != b.start { return a.start < b.start }
        if a.end != b.end { return a.end < b.end }
        return a.ref < b.ref
    }

    private func uniqueByRef(_ workouts: [Workout]) -> [Workout] {
        var result: [SourceRef: Workout] = [:]
        for workout in workouts {
            if let existing = result[workout.ref] {
                result[workout.ref] = (existing.end, existing.activityName) >= (workout.end, workout.activityName) ? existing : workout
            } else {
                result[workout.ref] = workout
            }
        }
        return Array(result.values)
    }
}

struct ResolvedOverrides {
    private(set) var groups: [[SourceRef]] = []
    private var apart = Set<Set<SourceRef>>()

    init(_ overrides: [DedupOverride]) {
        var groupSets: [Set<SourceRef>] = []
        for override in overrides {
            switch override {
            case let .merge(refs):
                var combined = Set(refs)
                groupSets.removeAll { group in
                    guard !group.isDisjoint(with: combined) else { return false }
                    combined.formUnion(group)
                    return true
                }
                apart = apart.filter { !$0.isSubset(of: combined) }
                groupSets.append(combined)
            case let .detach(member, others):
                for other in others where other != member {
                    apart.insert([member, other])
                }
                groupSets = groupSets.map { $0.subtracting([member]) }
            }
        }
        groups = groupSets.filter { $0.count > 1 }.map { $0.sorted() }.sorted { $0[0] < $1[0] }
    }

    func areApart(_ a: SourceRef, _ b: SourceRef) -> Bool {
        apart.contains([a, b])
    }
}
