import Foundation

/// A value of a training and the source recording it was taken from.
public struct Sourced<Value: Hashable & Codable & Sendable>: Hashable, Codable, Sendable {
    public var value: Value
    public var source: DataSource

    public init(_ value: Value, from source: DataSource) {
        self.value = value
        self.source = source
    }
}

public struct Coordinate: Hashable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// A workout as the user did it once: the members of a `WorkoutCluster` with one value chosen per measure.
public struct Training: Identifiable, Hashable, Codable, Sendable {
    /// The id of the cluster.
    public var id: String
    public var day: LocalDate
    public var start: Date
    public var end: Date
    public var sport: Sourced<ActivityType>
    public var category: ActivityCategory
    /// The category of the primary recording, as dedup saw it; the journal's auto tags use it. nil in trainings
    /// cached before it existed.
    public var primaryCategory: ActivityCategory?
    public var activeDuration: Sourced<TimeInterval>?
    public var distanceMeters: Sourced<Double>?
    public var energyKcal: Sourced<Double>?
    /// TRIMP over the span.
    public var effort: Double
    public var exertion: Double
    public var averageHeartRate: Double?
    public var maxHeartRate: Double?
    /// The held peak (`WorkoutExertion.peak`), what the max heart rate estimate reads; nil without a fine source.
    public var peakHeartRate: Double?
    public var isOutdoor: Bool
    public var location: Coordinate?
    /// Members in priority order.
    public var sources: [SourceRef]

    public var span: TimeInterval { end.timeIntervalSince(start) }
    public var duration: TimeInterval { activeDuration?.value ?? span }
}

public struct TrainingConfig: Sendable, Hashable {
    /// A member whose duration is below this share of the longest member's started late or stopped early,
    /// so its distance and calories are too small.
    public var candidateDurationRatio = 0.9

    public init() {}
}

/// Chooses each value of a training from one of the cluster's members; values are never summed or averaged.
public struct TrainingBuilder: Sendable {
    public var config: TrainingConfig

    public init(config: TrainingConfig = .init()) {
        self.config = config
    }

    /// Relies on `cluster.members` being in priority order, as `WorkoutDeduplicator` sorts them.
    public func training(_ cluster: WorkoutCluster, exertion: WorkoutExertion, timeZone: TimeZone) -> Training {
        let members = cluster.members
        let sportMember = members.first { $0.sport != .workout } ?? cluster.primary
        let sport = sportMember.sport
        let category = sport.info?.category ?? sportMember.category
        return Training(
            id: cluster.id, day: cluster.localDay(fallback: timeZone), start: cluster.start, end: cluster.end,
            sport: Sourced(sport, from: sportMember.source), category: category, primaryCategory: cluster.primary.category,
            activeDuration: members.first { ($0.activeDuration ?? 0) > 0 }.map { Sourced($0.activeDuration!, from: $0.source) },
            distanceMeters: distance(members, sport: sport),
            energyKcal: candidates(members, having: \.energyKcal).first.map { Sourced($0.energyKcal!, from: $0.source) },
            effort: exertion.trimp, exertion: exertion.exertion,
            averageHeartRate: exertion.averageHeartRate, maxHeartRate: exertion.maxHeartRate, peakHeartRate: exertion.peak,
            isOutdoor: isOutdoor(members, sport: sport),
            location: members.lazy.compactMap(Self.coordinate).first,
            sources: cluster.memberRefs
        )
    }

    private static let sportsWithOuraDistance: Set<ActivityType> = [.running, .walking, .hiking]

    private func distance(_ members: [Workout], sport: ActivityType) -> Sourced<Double>? {
        let counted = members.filter { member in
            !Self.isOura(member) || hasTrack(member, in: members) || Self.sportsWithOuraDistance.contains(sport)
        }
        let ranked = candidates(counted, having: \.distanceMeters, longest: longestDuration(members))
        let chosen = ranked.first { hasTrack($0, in: members) } ?? ranked.first
        return chosen.map { Sourced($0.distanceMeters!, from: $0.source) }
    }

    private func candidates(_ members: [Workout], having value: KeyPath<Workout, Double?>) -> [Workout] {
        candidates(members, having: value, longest: longestDuration(members))
    }

    /// Members with the value that last nearly as long as the longest member; otherwise the longest one with it.
    private func candidates(_ members: [Workout], having value: KeyPath<Workout, Double?>, longest: TimeInterval) -> [Workout] {
        let withValue = members.filter { ($0[keyPath: value] ?? 0) > 0 }
        let nearlyFull = withValue.filter { $0.duration >= config.candidateDurationRatio * longest }
        guard nearlyFull.isEmpty else { return nearlyFull }
        guard let longestWithValue = withValue.map(\.duration).max() else { return [] }
        return withValue.first { $0.duration == longestWithValue }.map { [$0] } ?? []
    }

    private func longestDuration(_ members: [Workout]) -> TimeInterval {
        members.map(\.duration).max() ?? 0
    }

    /// Oura via its API and via Health are one device: a track of either is a track of both.
    private func hasTrack(_ member: Workout, in members: [Workout]) -> Bool {
        if member.hasRoute == true { return true }
        return Self.isOura(member) && members.contains { Self.isOura($0) && $0.hasRoute == true }
    }

    private func isOutdoor(_ members: [Workout], sport: ActivityType) -> Bool {
        if members.contains(where: { $0.hasRoute == true }) { return true }
        if let indoor = members.lazy.compactMap(\.isIndoor).first { return !indoor }
        return sport.isOutdoorByDefault
    }

    private static func isOura(_ workout: Workout) -> Bool {
        workout.source == .ouraAPI || workout.source == .ouraViaHealthKit
    }

    private static func coordinate(_ workout: Workout) -> Coordinate? {
        guard let latitude = workout.startLatitude, let longitude = workout.startLongitude else { return nil }
        return Coordinate(latitude: latitude, longitude: longitude)
    }
}
