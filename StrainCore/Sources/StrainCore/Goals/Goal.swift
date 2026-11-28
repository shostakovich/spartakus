import Foundation

/// What a goal measures: a training measure or daylight. A string key rather than a closed enum, so measures of
/// newer versions survive decoding and merging on older ones.
public struct GoalMeasure: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ measure: TrainingMeasure) {
        rawValue = measure.rawValue
    }

    public static let duration = Self(.duration)
    public static let effort = Self(.effort)
    public static let energy = Self(.energy)
    public static let distance = Self(.distance)
    public static let count = Self(.count)
    /// Minutes of daylight per day, from the watch and outdoor trainings.
    public static let daylight = Self(rawValue: "daylight")

    /// The measures this version can compute, in the order the goal sheet offers them.
    public static let known: [GoalMeasure] = TrainingMeasure.allCases.map(Self.init) + [.daylight]

    /// Nil for a measure this version doesn't know.
    public var trainingMeasure: TrainingMeasure? { TrainingMeasure(rawValue: rawValue) }

    /// A distance across all sports would add up kilometres of swimming and cycling.
    public var requiresFilter: Bool { self == .distance }

    /// Daylight belongs to the day, not to a sport.
    public var forbidsFilter: Bool { self == .daylight }
}

public enum GoalPeriod: String, Codable, CaseIterable, Hashable, Sendable {
    case day
    case week
    case month
    case year

    /// The period containing `day`, counted up to `day`.
    public func window(containing day: LocalDate) -> PeriodWindow {
        let start: LocalDate, end: LocalDate
        switch self {
        case .day:
            start = day
            end = day
        case .week:
            start = day.startOfWeek
            end = start.adding(days: 6)
        case .month:
            start = LocalDate(year: day.year, month: day.month, day: 1)
            end = start.adding(months: 1).adding(days: -1)
        case .year:
            start = LocalDate(year: day.year, month: 1, day: 1)
            end = LocalDate(year: day.year, month: 12, day: 31)
        }
        return PeriodWindow(start: start, through: day, end: end)
    }
}

/// A recurring target the user sets (Ziel), e.g. "15,000 km cycling per year". Synced through iCloud key-value
/// storage like the journal; a deletion stays as a marker so it wins over older edits on other devices.
public struct Goal: Identifiable, Hashable, Sendable {
    public var id: String
    public var measure: GoalMeasure
    public var filter: TrainingFilter
    /// In the measure's base unit: seconds, TRIMP, kilocalories, metres, trainings or minutes of daylight.
    public var target: Double
    public var period: GoalPeriod
    public var createdAt: Date
    public var modifiedAt: Date
    public var isDeleted: Bool

    public init(id: String = UUID().uuidString, measure: GoalMeasure, filter: TrainingFilter, target: Double, period: GoalPeriod,
                createdAt: Date = .now, modifiedAt: Date = .now, isDeleted: Bool = false) {
        self.id = id
        self.measure = measure
        self.filter = filter
        self.target = target
        self.period = period
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.isDeleted = isDeleted
    }

    public var isValid: Bool {
        target > 0 && target.isFinite && !(measure.requiresFilter && filter == .all) && !(measure.forbidsFilter && filter != .all)
    }

    /// Deterministic order for merging: the later change wins, ties are broken by content.
    func isNewer(than other: Goal) -> Bool {
        let lhs = (modifiedAt, isDeleted ? 1 : 0, contentKey), rhs = (other.modifiedAt, other.isDeleted ? 1 : 0, other.contentKey)
        return lhs > rhs
    }

    private var contentKey: String {
        [measure.rawValue, filterKey.category ?? "", filterKey.sport ?? "", "\(target)", period.rawValue, "\(createdAt.timeIntervalSince1970)"]
            .joined(separator: "|")
    }

    private var filterKey: (category: String?, sport: String?) {
        switch filter {
        case .all: (nil, nil)
        case let .category(category): (category.rawValue, nil)
        case let .sport(sport): (nil, sport.rawValue)
        }
    }
}

extension Goal: Codable {
    enum CodingKeys: String, CodingKey { case id, measure, category, sport, target, period, createdAt, modifiedAt, isDeleted }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        measure = try container.decode(GoalMeasure.self, forKey: .measure)
        if let sport = try container.decodeIfPresent(ActivityType.self, forKey: .sport) {
            filter = .sport(sport)
        } else if let category = try container.decodeIfPresent(ActivityCategory.self, forKey: .category) {
            filter = .category(category)
        } else {
            filter = .all
        }
        target = try container.decode(Double.self, forKey: .target)
        period = try container.decode(GoalPeriod.self, forKey: .period)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
        isDeleted = try container.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(measure, forKey: .measure)
        try container.encodeIfPresent(filterKey.category, forKey: .category)
        try container.encodeIfPresent(filterKey.sport, forKey: .sport)
        try container.encode(target, forKey: .target)
        try container.encode(period, forKey: .period)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(modifiedAt, forKey: .modifiedAt)
        try container.encode(isDeleted, forKey: .isDeleted)
    }
}

/// All goals, deleted ones as markers, as synced through iCloud key-value storage.
public struct GoalSet: Codable, Hashable, Sendable {
    public private(set) var goals: [String: Goal]

    public init(_ goals: [Goal] = []) {
        self.goals = Dictionary(goals.map { ($0.id, $0) }, uniquingKeysWith: { $0.isNewer(than: $1) ? $0 : $1 })
    }

    public init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode([Goal].self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(goals.values.sorted { $0.id < $1.id })
    }

    /// The goals of synced data, empty when there is none. Nil when the data can't be read, e.g. a goal of a newer
    /// version: it must then not be overwritten, or those goals and their deletion markers would be lost.
    public static func stored(_ data: Data?, decoder: JSONDecoder = JSONDecoder()) -> GoalSet? {
        guard let data else { return GoalSet() }
        return try? decoder.decode(GoalSet.self, from: data)
    }

    public func goal(id: String) -> Goal? { goals[id] }

    public mutating func set(_ goal: Goal) { goals[goal.id] = goal }

    /// The goals the user sees, oldest first.
    public var active: [Goal] {
        goals.values.filter { !$0.isDeleted }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    /// Per id the newer goal. Commutative and idempotent.
    public static func merge(_ a: GoalSet, _ b: GoalSet) -> GoalSet {
        var merged = a
        for (id, goal) in b.goals {
            if let existing = merged.goals[id], !goal.isNewer(than: existing) { continue }
            merged.goals[id] = goal
        }
        return merged
    }
}
