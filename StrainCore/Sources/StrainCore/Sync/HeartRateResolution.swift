import Foundation

/// How finely one source records heart rate inside trainings, measured on the device for *Messwerte*: whether a
/// source is fine enough to give peaks (`WorkoutPeakFinder.isFine` decides that) and whether Health hands out series
/// samples.
public struct HeartRateResolution: Hashable, Sendable, Identifiable {
    public var source: DataSource
    public var bundleID: String?
    /// Trainings of this source that had heart rate.
    public var workouts: Int
    public var samples: Int
    /// Median seconds between two samples of the same training.
    public var medianSpacing: TimeInterval?
    /// Samples that stand for several measurements (HealthKit `count > 1`).
    public var seriesSamples: Int

    public var id: String { "\(source.rawValue)|\(bundleID ?? "")" }

    /// One heart-rate sample inside a training, as read from the source.
    public struct Observation: Hashable, Sendable {
        public var workoutID: String
        public var source: DataSource
        public var bundleID: String?
        public var timestamp: Date
        /// Measurements the sample stands for; 1 for a plain sample.
        public var count: Int

        public init(workoutID: String, source: DataSource, bundleID: String?, timestamp: Date, count: Int = 1) {
            self.workoutID = workoutID
            self.source = source
            self.bundleID = bundleID
            self.timestamp = timestamp
            self.count = count
        }
    }

    /// One entry per source and app, finest first.
    public static func survey(_ observations: [Observation]) -> [HeartRateResolution] {
        struct Key: Hashable { let source: DataSource; let bundleID: String? }
        return Dictionary(grouping: observations) { Key(source: $0.source, bundleID: $0.bundleID) }
            .map { key, samples in
                let byWorkout = Dictionary(grouping: samples, by: \.workoutID)
                let gaps = byWorkout.values.flatMap { workout -> [TimeInterval] in
                    let times = workout.map(\.timestamp).sorted()
                    return zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }
                }
                return HeartRateResolution(source: key.source, bundleID: key.bundleID, workouts: byWorkout.count,
                                           samples: samples.count, medianSpacing: median(gaps),
                                           seriesSamples: samples.filter { $0.count > 1 }.count)
            }
            .sorted { ($0.medianSpacing ?? .infinity, $0.id) < ($1.medianSpacing ?? .infinity, $1.id) }
    }
}
