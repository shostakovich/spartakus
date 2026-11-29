import Foundation

/// The GPS track of one recording: every location the device saved, in time order. Kept apart from the recording
/// and read only when a training is opened; the recording itself only carries the start, rounded to about 1 km.
public struct WorkoutTrack: Hashable, Sendable {
    public struct Point: Hashable, Sendable {
        public var time: Date
        public var latitude: Double
        public var longitude: Double
        /// Metres above sea level; nil when the device didn't measure it.
        public var altitude: Double?

        public init(time: Date, latitude: Double, longitude: Double, altitude: Double? = nil) {
            self.time = time
            self.latitude = latitude
            self.longitude = longitude
            self.altitude = altitude
        }

        public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
    }

    /// The recording the track belongs to.
    public var workout: SourceRef
    public var points: [Point]

    public init(workout: SourceRef, points: [Point]) {
        self.workout = workout
        // At the precision the codec keeps, so a track read back equals the one stored.
        self.points = points.sorted { $0.time < $1.time }.map(Self.rounded)
    }

    public var start: Coordinate? { points.first?.coordinate }

    // MARK: Codec

    public enum CodecError: Error, Equatable {
        case unsupportedVersion(UInt8)
        case truncated
    }

    /// Deterministic: version, count, then per point the time (ms), latitude and longitude (1e-6°, about 10 cm) and
    /// altitude (dm, or a marker without one) as zigzag varint deltas, zlib compressed.
    public func encoded() throws -> Data {
        var bytes: [UInt8] = [1]
        VarintCodec.append(UInt64(points.count), to: &bytes)
        var previous = (time: Int64(0), latitude: Int64(0), longitude: Int64(0), altitude: Int64(0))
        for point in points {
            let time = Int64((point.time.timeIntervalSince1970 * 1000).rounded())
            let latitude = Int64((point.latitude * 1e6).rounded()), longitude = Int64((point.longitude * 1e6).rounded())
            VarintCodec.append(VarintCodec.zigzag(time - previous.time), to: &bytes)
            VarintCodec.append(VarintCodec.zigzag(latitude - previous.latitude), to: &bytes)
            VarintCodec.append(VarintCodec.zigzag(longitude - previous.longitude), to: &bytes)
            if let altitude = point.altitude {
                let decimetres = Int64((altitude * 10).rounded())
                bytes.append(1)
                VarintCodec.append(VarintCodec.zigzag(decimetres - previous.altitude), to: &bytes)
                previous.altitude = decimetres
            } else {
                bytes.append(0)
            }
            previous = (time, latitude, longitude, previous.altitude)
        }
        return try (Data(bytes) as NSData).compressed(using: .zlib) as Data
    }

    public init(workout: SourceRef, encoded data: Data) throws {
        let bytes = [UInt8](try (data as NSData).decompressed(using: .zlib) as Data)
        guard let version = bytes.first else { throw CodecError.truncated }
        guard version == 1 else { throw CodecError.unsupportedVersion(version) }
        var index = 1
        let count = try VarintCodec.read(bytes, &index)
        var points: [Point] = []
        points.reserveCapacity(VarintCodec.capacity(count, bytes: bytes.count))
        var time: Int64 = 0, latitude: Int64 = 0, longitude: Int64 = 0, altitude: Int64 = 0
        for _ in 0..<count {
            time = try VarintCodec.adding(time, bytes, &index)
            latitude = try VarintCodec.adding(latitude, bytes, &index)
            longitude = try VarintCodec.adding(longitude, bytes, &index)
            guard index < bytes.count else { throw CodecError.truncated }
            let hasAltitude = bytes[index] == 1
            index += 1
            if hasAltitude { altitude = try VarintCodec.adding(altitude, bytes, &index) }
            points.append(Point(time: Date(timeIntervalSince1970: Double(time) / 1000), latitude: Double(latitude) / 1e6,
                                longitude: Double(longitude) / 1e6, altitude: hasAltitude ? Double(altitude) / 10 : nil))
        }
        self.workout = workout
        self.points = points
    }

    private static func rounded(_ point: Point) -> Point {
        Point(time: Date(timeIntervalSince1970: (point.time.timeIntervalSince1970 * 1000).rounded() / 1000),
              latitude: (point.latitude * 1e6).rounded() / 1e6, longitude: (point.longitude * 1e6).rounded() / 1e6,
              altitude: point.altitude.map { ($0 * 10).rounded() / 10 })
    }
}
