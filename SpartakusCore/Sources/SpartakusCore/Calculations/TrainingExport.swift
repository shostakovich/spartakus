import Foundation

/// Every training with each source's raw values next to the chosen values, for checking the choice rules on real data.
public struct TrainingExport: Codable, Hashable, Sendable {
    public static let currentVersion = 1
    /// Numeric values of two sources further apart than this share disagree.
    public static let tolerance = 0.05

    /// A value a source recording has and a training chooses or compares.
    public enum Measure: String, Codable, Hashable, Sendable, CaseIterable {
        case sport
        case spanSeconds
        case activeDuration
        case distanceMeters
        case energyKcal
        case hasRoute
        case isIndoor
    }

    /// One source recording as it was stored.
    public struct Recording: Codable, Hashable, Sendable {
        public var ref: String
        public var source: DataSource
        public var sourceBundleID: String?
        public var activityName: String
        public var sport: ActivityType
        public var category: ActivityCategory
        public var start: Date
        public var end: Date
        public var timeZone: String?
        public var spanSeconds: TimeInterval
        public var activeDuration: TimeInterval?
        public var distanceMeters: Double?
        public var energyKcal: Double?
        public var hasRoute: Bool?
        public var isIndoor: Bool?
        public var startLatitude: Double?
        public var startLongitude: Double?
        /// The training's values taken from this recording.
        public var chosenFor: [Measure]
    }

    public struct Entry: Codable, Hashable, Sendable {
        public var training: Training
        /// Members in priority order.
        public var recordings: [Recording]
        /// Measures on which the recordings disagree: different values, or a value only some of them have.
        public var disagreements: [Measure]
    }

    public var version: Int
    public var exportedAt: Date
    public var timeZone: String
    public var tolerance: Double
    public var trainingCount: Int
    public var multiSourceCount: Int
    public var disagreeingCount: Int
    /// Newest first.
    public var trainings: [Entry]

    public init(trainings: [Training], recordings: [Workout], exportedAt: Date, timeZone: TimeZone) {
        let byRef = Dictionary(recordings.map { ($0.ref, $0) }, uniquingKeysWith: { first, _ in first })
        let entries = trainings.sorted { $0.start > $1.start }.map { training in
            Self.entry(training, members: training.sources.compactMap { byRef[$0] })
        }
        version = Self.currentVersion
        self.exportedAt = exportedAt
        self.timeZone = timeZone.identifier
        tolerance = Self.tolerance
        trainingCount = entries.count
        multiSourceCount = entries.filter { $0.recordings.count > 1 }.count
        disagreeingCount = entries.filter { !$0.disagreements.isEmpty }.count
        self.trainings = entries
    }

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> TrainingExport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(TrainingExport.self, from: data)
    }

    private static func entry(_ training: Training, members: [Workout]) -> Entry {
        let chosen = ChosenMembers(training, members: members)
        let recordings = members.indices.map { index in
            recording(members[index], chosenFor: chosen.measures(ofMemberAt: index))
        }
        return Entry(training: training, recordings: recordings, disagreements: disagreements(members))
    }

    private static func recording(_ workout: Workout, chosenFor: [Measure]) -> Recording {
        Recording(
            ref: workout.ref.description, source: workout.source, sourceBundleID: workout.sourceBundleID,
            activityName: workout.activityName, sport: workout.sport, category: workout.category,
            start: workout.start, end: workout.end, timeZone: workout.timeZoneIdentifier, spanSeconds: workout.duration,
            activeDuration: workout.activeDuration, distanceMeters: workout.distanceMeters, energyKcal: workout.energyKcal,
            hasRoute: workout.hasRoute, isIndoor: workout.isIndoor,
            startLatitude: workout.startLatitude, startLongitude: workout.startLongitude, chosenFor: chosenFor
        )
    }

    private static func disagreements(_ members: [Workout]) -> [Measure] {
        guard members.count > 1 else { return [] }
        return Measure.allCases.filter { measure in
            switch measure {
            case .sport: Set(members.map(\.sport)).count > 1
            case .spanSeconds: differ(members.map(\.duration))
            case .activeDuration: differ(members.map(\.activeDuration), of: members.count)
            case .distanceMeters: differ(members.map(\.distanceMeters), of: members.count)
            case .energyKcal: differ(members.map(\.energyKcal), of: members.count)
            case .hasRoute: Set(members.compactMap(\.hasRoute)).count > 1
            case .isIndoor: Set(members.compactMap(\.isIndoor)).count > 1
            }
        }
    }

    private static func differ(_ values: [Double?], of memberCount: Int) -> Bool {
        let present = values.compactMap { $0 }.filter { $0 > 0 }
        return !present.isEmpty && (present.count < memberCount || differ(present))
    }

    private static func differ(_ values: [Double]) -> Bool {
        guard let low = values.min(), let high = values.max(), high > 0 else { return false }
        return (high - low) / high > tolerance
    }
}

/// Which member each sourced value came from: the first member in priority order with that source and that value.
private struct ChosenMembers {
    private var measuresByMember: [Int: [TrainingExport.Measure]] = [:]

    init(_ training: Training, members: [Workout]) {
        mark(.sport, training.sport, in: members) { $0.sport }
        mark(.activeDuration, training.activeDuration, in: members) { $0.activeDuration }
        mark(.distanceMeters, training.distanceMeters, in: members) { $0.distanceMeters }
        mark(.energyKcal, training.energyKcal, in: members) { $0.energyKcal }
    }

    func measures(ofMemberAt index: Int) -> [TrainingExport.Measure] {
        measuresByMember[index] ?? []
    }

    private mutating func mark<Value>(_ measure: TrainingExport.Measure, _ chosen: Sourced<Value>?, in members: [Workout],
                                      value: (Workout) -> Value?) {
        guard let chosen,
              let index = members.firstIndex(where: { $0.source == chosen.source && value($0) == chosen.value }) else { return }
        measuresByMember[index, default: []].append(measure)
    }
}
