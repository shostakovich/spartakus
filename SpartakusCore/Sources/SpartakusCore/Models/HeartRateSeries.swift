import Foundation

extension HeartRateSample {
    /// A heart-rate sample has no id of its own once it lives in a series: its source, app and time (to the
    /// millisecond) are its identity. A source that delivers it again (a window sync, a full resync, another page)
    /// replaces it instead of adding a second one. Time is rounded to milliseconds and bpm to tenths, exactly as a
    /// series stores them, so a sample read back equals the one that went in.
    public init(seriesSource source: DataSource, bundleID: String?, timestamp: Date, bpm: Double, context: HeartRateContext) {
        let milliseconds = HeartRateSeries.milliseconds(timestamp)
        self.init(ref: Self.seriesRef(source: source, bundleID: bundleID, milliseconds: milliseconds),
                  timestamp: HeartRateSeries.date(milliseconds), bpm: HeartRateSeries.bpm(HeartRateSeries.tenths(bpm)),
                  context: context, sourceBundleID: bundleID)
    }

    static func seriesRef(source: DataSource, bundleID: String?, milliseconds: Int64) -> SourceRef {
        SourceRef(source: source, recordID: "t\(milliseconds)\(bundleID.map { "|\($0)" } ?? "")")
    }
}

/// Which series a sample belongs to: one per UTC day, source and app.
public struct HeartRateSeriesKey: Hashable, Sendable, Comparable {
    public var day: LocalDate
    public var source: DataSource
    public var bundleID: String?

    public init(day: LocalDate, source: DataSource, bundleID: String?) {
        self.day = day
        self.source = source
        self.bundleID = bundleID
    }

    public init(_ sample: HeartRateSample) {
        self.init(day: LocalDate(sample.timestamp, in: HeartRateSeries.utc), source: sample.source, bundleID: sample.sourceBundleID)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.day, lhs.source.rawValue, lhs.bundleID ?? "") < (rhs.day, rhs.source.rawValue, rhs.bundleID ?? "")
    }
}

/// The heart rate of one source and app over one UTC day at the source's own resolution, stored as one compact
/// blob instead of one row per sample.
public struct HeartRateSeries: Hashable, Sendable {
    public struct Point: Hashable, Sendable {
        /// Milliseconds since 1970.
        public var milliseconds: Int64
        /// Tenths of a beat per minute.
        public var tenths: Int64
        public var context: HeartRateContext

        public init(milliseconds: Int64, tenths: Int64, context: HeartRateContext) {
            self.milliseconds = milliseconds
            self.tenths = tenths
            self.context = context
        }

        public init(_ sample: HeartRateSample) {
            self.init(milliseconds: HeartRateSeries.milliseconds(sample.timestamp), tenths: HeartRateSeries.tenths(sample.bpm), context: sample.context)
        }

        public var date: Date { HeartRateSeries.date(milliseconds) }
    }

    public static let utc = TimeZone(identifier: "UTC")!

    public var key: HeartRateSeriesKey
    /// Ascending, one per millisecond.
    public private(set) var points: [Point]

    public init(key: HeartRateSeriesKey, points: [Point] = []) {
        self.key = key
        self.points = []
        merge(points)
    }

    /// Samples into their series. Samples are expected at series precision (`HeartRateSample(seriesSource:…)`).
    public static func grouped(_ samples: [HeartRateSample]) -> [HeartRateSeriesKey: [Point]] {
        Dictionary(grouping: samples, by: HeartRateSeriesKey.init).mapValues { $0.map(Point.init) }
    }

    public var samples: [HeartRateSample] {
        points.map {
            HeartRateSample(ref: HeartRateSample.seriesRef(source: key.source, bundleID: key.bundleID, milliseconds: $0.milliseconds),
                            timestamp: $0.date, bpm: Self.bpm($0.tenths), context: $0.context, sourceBundleID: key.bundleID)
        }
    }

    public var first: Date? { points.first?.date }
    public var last: Date? { points.last?.date }
    /// The first sample that is not workout heart rate: where all-day heart rate of the source begins.
    public var firstAllDay: Date? { points.first { $0.context != .workout }?.date }

    /// Adds `new`; a point at a time already present replaces it.
    public mutating func merge(_ new: [Point]) {
        guard !new.isEmpty else { return }
        var byTime = Dictionary(points.map { ($0.milliseconds, $0) }, uniquingKeysWith: { first, _ in first })
        for point in new { byTime[point.milliseconds] = point }
        points = byTime.values.sorted { $0.milliseconds < $1.milliseconds }
    }

    /// Removes the points inside `interval`, except those at a time in `keeping`. Returns the removed ones.
    @discardableResult
    public mutating func remove(in interval: DateInterval, keeping: Set<Int64> = []) -> [Point] {
        let start = Self.milliseconds(interval.start), end = Self.milliseconds(interval.end)
        var removed: [Point] = []
        points.removeAll { point in
            let goes = point.milliseconds >= start && point.milliseconds < end && !keeping.contains(point.milliseconds)
            if goes { removed.append(point) }
            return goes
        }
        return removed
    }

    // MARK: Codec

    public enum CodecError: Error, Equatable {
        case unsupportedVersion(UInt8)
        case truncated
    }

    /// Deterministic: version, count, then per point the time and bpm as zigzag varint deltas and the context,
    /// zlib compressed. A day at five-second resolution is a few kilobytes.
    public func encoded() throws -> Data {
        var bytes: [UInt8] = [1]
        VarintCodec.append(UInt64(points.count), to: &bytes)
        var time: Int64 = 0, bpm: Int64 = 0
        for point in points {
            VarintCodec.append(VarintCodec.zigzag(point.milliseconds - time), to: &bytes)
            VarintCodec.append(VarintCodec.zigzag(point.tenths - bpm), to: &bytes)
            bytes.append(Self.contextCode(point.context))
            time = point.milliseconds
            bpm = point.tenths
        }
        return try (Data(bytes) as NSData).compressed(using: .zlib) as Data
    }

    public init(key: HeartRateSeriesKey, encoded data: Data) throws {
        let bytes = [UInt8](try (data as NSData).decompressed(using: .zlib) as Data)
        guard let version = bytes.first else { throw CodecError.truncated }
        guard version == 1 else { throw CodecError.unsupportedVersion(version) }
        var index = 1
        let count = try VarintCodec.read(bytes, &index)
        var points: [Point] = []
        points.reserveCapacity(VarintCodec.capacity(count, bytes: bytes.count))
        var time: Int64 = 0, bpm: Int64 = 0
        for _ in 0..<count {
            time = try VarintCodec.adding(time, bytes, &index)
            bpm = try VarintCodec.adding(bpm, bytes, &index)
            guard index < bytes.count else { throw CodecError.truncated }
            points.append(Point(milliseconds: time, tenths: bpm, context: Self.context(bytes[index])))
            index += 1
        }
        self.key = key
        self.points = points
    }

    // MARK: Precision

    static func milliseconds(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
    static func date(_ milliseconds: Int64) -> Date { Date(timeIntervalSince1970: Double(milliseconds) / 1000) }
    static func tenths(_ bpm: Double) -> Int64 { Int64((bpm * 10).rounded()) }
    static func bpm(_ tenths: Int64) -> Double { Double(tenths) / 10 }

    private static func contextCode(_ context: HeartRateContext) -> UInt8 {
        switch context {
        case .allDay: 0
        case .workout: 1
        case .rest: 2
        }
    }

    private static func context(_ code: UInt8) -> HeartRateContext {
        switch code {
        case 1: .workout
        case 2: .rest
        default: .allDay
        }
    }
}
