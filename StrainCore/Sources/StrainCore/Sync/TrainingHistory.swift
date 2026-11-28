import Foundation

/// Heart rate of old trainings, loaded with the training history.
public enum WorkoutHeartRate {
    /// The samples inside `workouts`, one per source and minute (the granularity dedup works on), marked as
    /// workout heart rate. Their ids are stable, so loading a chunk again replaces them.
    public static func condense(_ samples: [HeartRateSample], inside workouts: [Workout]) -> [HeartRateSample] {
        let windows = workouts.map(\.interval).merged()
        let inside = samples.filter { sample in contains(windows, sample.timestamp) }
        return PackedHeartRate.pack(inside).flatMap { $0.unpacked() }.map { sample in
            var sample = sample
            sample.context = .workout
            return sample
        }
    }

    /// Binary search over sorted, disjoint windows.
    private static func contains(_ windows: [DateInterval], _ date: Date) -> Bool {
        var low = 0, high = windows.count
        while low < high {
            let mid = (low + high) / 2
            if windows[mid].end < date { low = mid + 1 } else { high = mid }
        }
        return low < windows.count && windows[low].contains(date)
    }
}

/// Which of the days to recompute get which derived values. Days before all-day heart rate exists get only
/// their trainings: no day strain, no training load and no workout peaks for the max heart rate estimate.
public struct DerivedDays: Hashable, Sendable {
    public var full: [LocalDate]
    public var trainingsOnly: [LocalDate]

    /// `allDayHeartRateFrom`: the day of the first heart rate that is not workout heart rate.
    public init(_ days: Set<LocalDate>, allDayHeartRateFrom: LocalDate?, today: LocalDate) {
        let past = days.filter { $0 <= today }.sorted()
        full = past.filter { Self.hasDayValues($0, allDayHeartRateFrom: allDayHeartRateFrom) }
        trainingsOnly = past.filter { !Self.hasDayValues($0, allDayHeartRateFrom: allDayHeartRateFrom) }
    }

    /// Whether a day gets a day strain, training load and auto tags; before all-day heart rate it only has trainings.
    public static func hasDayValues(_ day: LocalDate, allDayHeartRateFrom: LocalDate?) -> Bool {
        allDayHeartRateFrom.map { day >= $0 } ?? false
    }
}
