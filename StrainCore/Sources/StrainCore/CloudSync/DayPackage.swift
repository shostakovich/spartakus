import Foundation

/// Everything one primary device knows about one local day, shipped to the other devices.
/// Heart rate is condensed to one value per source and minute, exactly the granularity dedup works on.
public struct DayPackage: Codable, Hashable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var day: LocalDate
    public var timeZoneIdentifier: String
    public var workouts: [Workout]
    public var nights: [NightlyRecovery]
    public var activities: [DailyActivity]
    public var heartRates: [PackedHeartRate]
    /// Added after version 1 shipped: optional in the JSON and left out when empty, so packages of days
    /// without vitals keep their bytes and hash, and older receivers simply ignore the field.
    public var vitals: [VitalSample]
    /// Added later the same way as `vitals`.
    public var mindful: [MindfulSession]
    /// Added later the same way as `vitals`.
    public var daylight: [DaylightSample]

    public var timeZone: TimeZone { TimeZone(identifier: timeZoneIdentifier) ?? .current }
    public var interval: DateInterval { day.interval(in: timeZone) }

    /// Picks the records that belong to `day` (workouts by start, nights by wake-up, heart rate by timestamp).
    public init(day: LocalDate, timeZone: TimeZone, workouts: [Workout], nights: [NightlyRecovery],
                activities: [DailyActivity], heartRates: [HeartRateSample], vitals: [VitalSample] = [],
                mindful: [MindfulSession] = [], daylight: [DaylightSample] = []) {
        let interval = day.interval(in: timeZone)
        let inDay = { (date: Date) in date >= interval.start && date < interval.end }
        version = Self.currentVersion
        self.day = day
        timeZoneIdentifier = timeZone.identifier
        self.workouts = workouts.filter { inDay($0.start) }.sorted { $0.ref < $1.ref }
        self.nights = nights.filter { inDay($0.sleepEnd) }.sorted { $0.ref < $1.ref }
        self.activities = activities.filter { $0.day == day }.sorted { $0.ref < $1.ref }
        self.heartRates = PackedHeartRate.pack(heartRates.filter { inDay($0.timestamp) })
        self.vitals = vitals.filter { $0.day == day }.sorted { $0.ref < $1.ref }
        self.mindful = mindful.filter { $0.day == day }.sorted { $0.ref < $1.ref }
        self.daylight = daylight.filter { $0.day == day }.sorted { $0.ref < $1.ref }
    }

    enum CodingKeys: String, CodingKey {
        case version, day, timeZoneIdentifier, workouts, nights, activities, heartRates, vitals, mindful, daylight
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        day = try container.decode(LocalDate.self, forKey: .day)
        timeZoneIdentifier = try container.decode(String.self, forKey: .timeZoneIdentifier)
        workouts = try container.decode([Workout].self, forKey: .workouts)
        nights = try container.decode([NightlyRecovery].self, forKey: .nights)
        activities = try container.decode([DailyActivity].self, forKey: .activities)
        heartRates = try container.decode([PackedHeartRate].self, forKey: .heartRates)
        vitals = try container.decodeIfPresent([VitalSample].self, forKey: .vitals) ?? []
        mindful = try container.decodeIfPresent([MindfulSession].self, forKey: .mindful) ?? []
        daylight = try container.decodeIfPresent([DaylightSample].self, forKey: .daylight) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(day, forKey: .day)
        try container.encode(timeZoneIdentifier, forKey: .timeZoneIdentifier)
        try container.encode(workouts, forKey: .workouts)
        try container.encode(nights, forKey: .nights)
        try container.encode(activities, forKey: .activities)
        try container.encode(heartRates, forKey: .heartRates)
        if !vitals.isEmpty { try container.encode(vitals, forKey: .vitals) }
        if !mindful.isEmpty { try container.encode(mindful, forKey: .mindful) }
        if !daylight.isEmpty { try container.encode(daylight, forKey: .daylight) }
    }

    public var unpackedHeartRates: [HeartRateSample] {
        heartRates.flatMap { $0.unpacked() }
    }

    public var isEmpty: Bool {
        workouts.isEmpty && nights.isEmpty && activities.isEmpty && heartRates.isEmpty && vitals.isEmpty && mindful.isEmpty
            && daylight.isEmpty
    }
}

public struct PackedHeartRate: Codable, Hashable, Sendable {
    public var source: DataSource
    public var bundleID: String?
    /// Minutes since 1970, ascending.
    public var minutes: [Int]
    /// Tenths of a beat per minute.
    public var bpm: [Int]
    /// 0 = all day, 1 = workout, 2 = rest.
    public var contexts: [Int]

    static let validRange = 25.0...250.0

    static func pack(_ samples: [HeartRateSample]) -> [PackedHeartRate] {
        struct Key: Hashable { let source: DataSource; let bundleID: String? }
        let groups = Dictionary(grouping: samples.filter { validRange.contains($0.bpm) }) {
            Key(source: $0.source, bundleID: $0.sourceBundleID)
        }
        return groups.map { key, samples in
            let byMinute = Dictionary(grouping: samples) { Int(($0.timestamp.timeIntervalSince1970 / 60).rounded(.down)) }
            let minutes = byMinute.keys.sorted()
            return PackedHeartRate(
                source: key.source, bundleID: key.bundleID, minutes: minutes,
                bpm: minutes.map { minute in
                    let values = byMinute[minute]!.map(\.bpm)
                    return Int((values.reduce(0, +) / Double(values.count) * 10).rounded())
                },
                contexts: minutes.map { minute in
                    let contexts = Set(byMinute[minute]!.map(\.context))
                    if contexts.contains(.workout) { return 1 }
                    return contexts == [.rest] ? 2 : 0
                }
            )
        }
        .sorted { ($0.source.rawValue, $0.bundleID ?? "") < ($1.source.rawValue, $1.bundleID ?? "") }
    }

    func unpacked() -> [HeartRateSample] {
        zip(minutes, zip(bpm, contexts)).map { minute, values in
            HeartRateSample(
                ref: SourceRef(source: source, recordID: "m\(minute)\(bundleID.map { "|\($0)" } ?? "")"),
                timestamp: Date(timeIntervalSince1970: Double(minute) * 60),
                bpm: Double(values.0) / 10,
                context: values.1 == 1 ? .workout : (values.1 == 2 ? .rest : .allDay),
                sourceBundleID: bundleID
            )
        }
    }
}

public struct EncodedPackage: Hashable, Sendable {
    public var day: LocalDate
    public var version: Int
    public var hash: String
    public var payload: Data

    public init(day: LocalDate, version: Int, hash: String, payload: Data) {
        self.day = day
        self.version = version
        self.hash = hash
        self.payload = payload
    }
}

public enum DayPackageCodec {
    public enum Error: Swift.Error, Equatable {
        case unsupportedVersion(Int)
    }

    /// Deterministic: the same package always produces the same bytes and hash.
    public static func encode(_ package: DayPackage) throws -> EncodedPackage {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        let json = try encoder.encode(package)
        let compressed = try (json as NSData).compressed(using: .zlib) as Data
        return EncodedPackage(day: package.day, version: package.version, hash: fnv1a(json), payload: compressed)
    }

    public static func decode(_ encoded: EncodedPackage) throws -> DayPackage {
        guard encoded.version <= DayPackage.currentVersion else { throw Error.unsupportedVersion(encoded.version) }
        let json = try (encoded.payload as NSData).decompressed(using: .zlib) as Data
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(DayPackage.self, from: json)
    }

    static func fnv1a(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
