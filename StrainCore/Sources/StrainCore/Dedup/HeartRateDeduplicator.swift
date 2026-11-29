import Foundation

public struct HeartRateMinute: Hashable, Codable, Sendable {
    public var start: Date
    public var bpm: Double
    public var source: DataSource
    public var isWorkout: Bool

    public init(start: Date, bpm: Double, source: DataSource, isWorkout: Bool) {
        self.start = start
        self.bpm = bpm
        self.source = source
        self.isWorkout = isWorkout
    }
}

public struct WorkoutWindow: Hashable, Sendable {
    public var source: DataSource
    public var interval: DateInterval

    public init(source: DataSource, interval: DateInterval) {
        self.source = source
        self.interval = interval
    }

    public init(_ workout: Workout) {
        self.init(source: workout.source, interval: workout.interval)
    }
}

/// Collapses samples from all sources into one value per time bucket, never mixing sources within a bucket.
public struct HeartRateDeduplicator: Sendable {
    public var bucketLength: TimeInterval
    public var priority: SourcePriority
    public var validRange: ClosedRange<Double>

    public init(bucketLength: TimeInterval = 60, priority: SourcePriority = .defaultWorkouts, validRange: ClosedRange<Double> = 25...250) {
        self.bucketLength = bucketLength
        self.priority = priority
        self.validRange = validRange
    }

    /// One mean per minute of the source chosen for it.
    public func deduplicate(_ samples: [HeartRateSample], workoutWindows: [WorkoutWindow] = []) -> [HeartRateMinute] {
        winners(samples, workoutWindows: workoutWindows).map { start, winner in
            let mean = winner.samples.map(\.bpm).reduce(0, +) / Double(winner.samples.count)
            return HeartRateMinute(start: start, bpm: mean, source: winner.source, isWorkout: winner.isWorkout)
        }
    }

    /// Every sample of the source chosen for its minute, at its own time: the same choice as `deduplicate`, at the
    /// source's own resolution. `start` is then the sample's time, not a minute.
    public func readings(_ samples: [HeartRateSample], workoutWindows: [WorkoutWindow] = []) -> [HeartRateMinute] {
        winners(samples, workoutWindows: workoutWindows).flatMap { _, winner in
            winner.samples.sorted { ($0.timestamp, $0.ref) < ($1.timestamp, $1.ref) }.map {
                HeartRateMinute(start: $0.timestamp, bpm: $0.bpm, source: winner.source, isWorkout: winner.isWorkout)
            }
        }
    }

    /// The winning source per bucket, oldest bucket first.
    private func winners(_ samples: [HeartRateSample], workoutWindows: [WorkoutWindow]) -> [(start: Date, winner: Candidate)] {
        var seen = Set<SourceRef>()
        var buckets: [Int64: [DataSource: [HeartRateSample]]] = [:]
        for sample in samples where validRange.contains(sample.bpm) && seen.insert(sample.ref).inserted {
            let bucket = Int64((sample.timestamp.timeIntervalSince1970 / bucketLength).rounded(.down))
            buckets[bucket, default: [:]][sample.source, default: []].append(sample)
        }

        let windowsBySource = Dictionary(grouping: workoutWindows, by: \.source)

        return buckets.keys.sorted().map { bucket in
            let bySource = buckets[bucket]!
            let start = Date(timeIntervalSince1970: Double(bucket) * bucketLength)
            let candidates = bySource.map { source, samples in
                Candidate(
                    source: source,
                    samples: samples,
                    isWorkout: samples.contains { $0.context == .workout }
                        || (windowsBySource[source] ?? []).contains { $0.interval.contains(start) }
                )
            }
            return (start, candidates.min { rankKey($0) < rankKey($1) }!)
        }
    }

    private struct Candidate {
        let source: DataSource
        let samples: [HeartRateSample]
        let isWorkout: Bool
    }

    private func rankKey(_ candidate: Candidate) -> (Int, Int, Int, String) {
        (candidate.isWorkout ? 0 : 1, priority.rank(of: candidate.source), -candidate.samples.count, candidate.source.rawValue)
    }
}
