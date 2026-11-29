import Foundation

/// Fewer points for drawing: the series is cut into `buckets` equal spans of time and each keeps its lowest and
/// highest point, so no peak and no dip disappears. A training of an hour at one sample a second becomes 2 × `buckets`.
public enum ChartThinning {
    public static func minMax(_ points: [HeartRateMinute], buckets: Int = 300) -> [HeartRateMinute] {
        guard points.count > 2 * buckets, let first = points.first?.start, let last = points.last?.start, last > first else { return points }
        let span = last.timeIntervalSince(first) / Double(buckets)
        let grouped = Dictionary(grouping: points) { min(buckets - 1, Int($0.start.timeIntervalSince(first) / span)) }
        return grouped.keys.sorted().flatMap { key -> [HeartRateMinute] in
            let bucket = grouped[key]!
            guard let low = bucket.min(by: { $0.bpm < $1.bpm }), let high = bucket.max(by: { $0.bpm < $1.bpm }) else { return [] }
            return low.start == high.start ? [low] : [low, high].sorted { $0.start < $1.start }
        }
    }
}
