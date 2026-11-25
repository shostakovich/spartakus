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

    public func deduplicate(_ samples: [HeartRateSample], workoutWindows: [WorkoutWindow] = []) -> [HeartRateMinute] {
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
            let winner = candidates.min { rankKey($0) < rankKey($1) }!
            let mean = winner.samples.map(\.bpm).reduce(0, +) / Double(winner.samples.count)
            return HeartRateMinute(start: start, bpm: mean, source: winner.source, isWorkout: winner.isWorkout)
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
