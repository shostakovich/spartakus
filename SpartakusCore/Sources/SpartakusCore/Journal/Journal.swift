import Foundation

/// A tag the user picks in the journal. Default tags have fixed ids; custom tags get a UUID.
public struct JournalTag: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var isCustom: Bool
    /// Custom tags only count on days saved after they were created (before, they could not be picked).
    public var createdAt: Date?
    /// For merging custom tags across devices.
    public var modifiedAt: Date?
    /// Hidden from the picker; old entries keep it.
    public var isArchived: Bool

    public init(id: String, name: String, isCustom: Bool = false, createdAt: Date? = nil, modifiedAt: Date? = nil, isArchived: Bool = false) {
        self.id = id
        self.name = name
        self.isCustom = isCustom
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.isArchived = isArchived
    }

    public static func custom(name: String, now: Date = .now) -> JournalTag {
        JournalTag(id: UUID().uuidString, name: name, isCustom: true, createdAt: now, modifiedAt: now)
    }
}

public enum JournalCatalog {
    /// In the order of the picker; the first five are "Häufig" until usage says otherwise.
    public static let defaults: [JournalTag] = [
        ("alkohol", "Alkohol"), ("spaetes-essen", "Spätes Essen"), ("bildschirm-im-bett", "Bildschirm im Bett"),
        ("stress", "Stress"), ("magnesium", "Magnesium"), ("koffein-spaet", "Koffein spät"),
        ("spaet-gearbeitet", "Spät gearbeitet"), ("sauna", "Sauna"), ("reise", "Reise"), ("krank", "Krank"),
        ("lesen-im-bett", "Lesen im Bett"), ("viel-zucker", "Viel Zucker"), ("massage", "Massage"), ("schlafmaske", "Schlafmaske"),
    ].map { JournalTag(id: $0.0, name: $0.1) }
}

/// One journal day: the manual tags and whether the day was saved. Only saved days count for manual tags;
/// a tag not picked on a saved day counts as "no". Auto tags are derived, only their deselection is stored.
public struct JournalEntry: Codable, Hashable, Sendable {
    public var day: LocalDate
    public var tags: Set<String>
    public var confirmed: Bool
    public var rejectedAutoTags: Set<AutoTag>
    public var modifiedAt: Date

    public init(day: LocalDate, tags: Set<String> = [], confirmed: Bool = false, rejectedAutoTags: Set<AutoTag> = [], modifiedAt: Date = .now) {
        self.day = day
        self.tags = tags
        self.confirmed = confirmed
        self.rejectedAutoTags = rejectedAutoTags
        self.modifiedAt = modifiedAt
    }

    enum CodingKeys: String, CodingKey { case day, tags, confirmed, rejectedAutoTags, modifiedAt }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        day = try container.decode(LocalDate.self, forKey: .day)
        tags = try container.decodeIfPresent(Set<String>.self, forKey: .tags) ?? []
        confirmed = try container.decodeIfPresent(Bool.self, forKey: .confirmed) ?? false
        // Auto tags added by a newer version are dropped instead of failing the whole journal.
        let rejected = try container.decodeIfPresent([String].self, forKey: .rejectedAutoTags) ?? []
        rejectedAutoTags = Set(rejected.compactMap(AutoTag.init(rawValue:)))
        modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(day, forKey: .day)
        try container.encode(tags.sorted(), forKey: .tags)
        try container.encode(confirmed, forKey: .confirmed)
        try container.encode(rejectedAutoTags.map(\.rawValue).sorted(), forKey: .rejectedAutoTags)
        try container.encode(modifiedAt, forKey: .modifiedAt)
    }

    /// Deterministic order for merging: the later edit wins, ties are broken by content.
    func isNewer(than other: JournalEntry) -> Bool {
        if modifiedAt != other.modifiedAt { return modifiedAt > other.modifiedAt }
        let lhs = (confirmed ? 1 : 0, tags.sorted().joined(separator: ","), rejectedAutoTags.map(\.rawValue).sorted().joined(separator: ","))
        let rhs = (other.confirmed ? 1 : 0, other.tags.sorted().joined(separator: ","), other.rejectedAutoTags.map(\.rawValue).sorted().joined(separator: ","))
        return lhs > rhs
    }
}

/// The whole journal, as synced through iCloud key-value storage (DECISIONS.md, 3).
public struct Journal: Codable, Hashable, Sendable {
    public private(set) var entries: [LocalDate: JournalEntry]
    public private(set) var customTags: [String: JournalTag]

    public init(entries: [JournalEntry] = [], customTags: [JournalTag] = []) {
        self.entries = Dictionary(entries.map { ($0.day, $0) }, uniquingKeysWith: { $0.isNewer(than: $1) ? $0 : $1 })
        self.customTags = Dictionary(customTags.map { ($0.id, $0) }, uniquingKeysWith: { Self.newer($0, $1) })
    }

    enum CodingKeys: String, CodingKey { case entries, customTags }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(entries: try container.decodeIfPresent([JournalEntry].self, forKey: .entries) ?? [],
                  customTags: try container.decodeIfPresent([JournalTag].self, forKey: .customTags) ?? [])
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(entries.values.sorted { $0.day < $1.day }, forKey: .entries)
        try container.encode(customTags.values.sorted { $0.id < $1.id }, forKey: .customTags)
    }

    public func entry(on day: LocalDate) -> JournalEntry? { entries[day] }

    public mutating func set(_ entry: JournalEntry) { entries[entry.day] = entry }

    public mutating func set(_ tag: JournalTag) { customTags[tag.id] = tag }

    /// Default tags, then custom tags by creation, without archived ones.
    public var catalog: [JournalTag] {
        JournalCatalog.defaults + customTags.values.filter { !$0.isArchived }
            .sorted { ($0.createdAt ?? .distantPast, $0.id) < ($1.createdAt ?? .distantPast, $1.id) }
    }

    public func tag(id: String) -> JournalTag? {
        JournalCatalog.defaults.first { $0.id == id } ?? customTags[id]
    }

    public var confirmedDays: Int { entries.values.filter(\.confirmed).count }

    /// The `count` tags picked most often on saved days; ties keep catalog order.
    public func frequentTags(count: Int = 5) -> [JournalTag] {
        var uses: [String: Int] = [:]
        for entry in entries.values where entry.confirmed {
            for tag in entry.tags { uses[tag, default: 0] += 1 }
        }
        let catalog = catalog
        return catalog.enumerated()
            .sorted { (uses[$0.element.id] ?? 0, -$0.offset) > (uses[$1.element.id] ?? 0, -$1.offset) }
            .prefix(count).map(\.element)
    }

    /// Per day the newer entry, custom tags by id the newer version. Commutative and idempotent.
    public static func merge(_ a: Journal, _ b: Journal) -> Journal {
        var merged = a
        for (day, entry) in b.entries {
            if let existing = merged.entries[day], !entry.isNewer(than: existing) { continue }
            merged.entries[day] = entry
        }
        for (id, tag) in b.customTags {
            merged.customTags[id] = merged.customTags[id].map { newer($0, tag) } ?? tag
        }
        return merged
    }

    private static func newer(_ a: JournalTag, _ b: JournalTag) -> JournalTag {
        let lhs = (a.modifiedAt ?? .distantPast, a.name, a.isArchived ? 1 : 0)
        let rhs = (b.modifiedAt ?? .distantPast, b.name, b.isArchived ? 1 : 0)
        return lhs >= rhs ? a : b
    }
}

// MARK: Auto tags

public enum AutoTag: String, Codable, Sendable, CaseIterable, Hashable {
    /// Journals on every device store rejected tags under the old name.
    case highExertion = "highStrain"
    case lateWorkout
    case restDay
    case strength
    case longWorkout
    case lateBedtime
    case yoga
    case meditation
}

public struct AutoTagConfig: Sendable, Hashable {
    public var highExertion = 65.0
    /// A workout ending less than this before sleep start is late.
    public var lateWorkoutHours = 3.0
    public var restDayMaximumExertion = 30.0
    public var longWorkoutMinutes = 90.0
    /// Sleep start at least this much after the usual time.
    public var lateBedtimeMinutes = 45.0

    public init() {}
}

/// Why an auto tag applies, for the detail line in the journal.
public enum AutoTagEvidence: Hashable, Sendable {
    case exertion(Double)
    case lateWorkout(category: ActivityCategory, end: Date, hoursBeforeSleep: Double)
    case restDay(exertion: Double)
    case strength(minutes: Double)
    case longWorkout(category: ActivityCategory, minutes: Double)
    case lateBedtime(start: Date, minutesLater: Double)
    case yoga(minutes: Double)
    case meditation(minutes: Double)
}

public struct AutoTagMatch: Hashable, Sendable {
    public var tag: AutoTag
    public var evidence: AutoTagEvidence
}

public struct WorkoutFact: Hashable, Sendable {
    public var category: ActivityCategory
    public var start: Date
    public var end: Date

    public init(category: ActivityCategory, start: Date, end: Date) {
        self.category = category
        self.start = start
        self.end = end
    }

    public var minutes: Double { end.timeIntervalSince(start) / 60 }
}

/// What is known about a day, enough to derive its auto tags.
public struct DayFacts: Hashable, Sendable {
    public var day: LocalDate
    /// nil: no activity data that day (before the heart-rate history), so activity tags can't be judged.
    public var exertion: Double?
    public var workouts: [WorkoutFact]
    /// nil: the day lies before the first mindfulness data.
    public var mindfulMinutes: Double?
    /// Sleep start of the night after the day (ending on the next day).
    public var nextSleepStart: Date?
    /// That sleep start against the usual one; nil without enough nights before.
    public var bedtimeDeltaMinutes: Double?

    public init(day: LocalDate, exertion: Double? = nil, workouts: [WorkoutFact] = [], mindfulMinutes: Double? = nil,
                nextSleepStart: Date? = nil, bedtimeDeltaMinutes: Double? = nil) {
        self.day = day
        self.exertion = exertion
        self.workouts = workouts
        self.mindfulMinutes = mindfulMinutes
        self.nextSleepStart = nextSleepStart
        self.bedtimeDeltaMinutes = bedtimeDeltaMinutes
    }
}

/// Auto tags come from data, also for the past. The user can turn one off per day.
public struct AutoTagger: Sendable {
    public var config: AutoTagConfig

    public init(config: AutoTagConfig = .init()) {
        self.config = config
    }

    /// Whether the day has the data to say yes or no for `tag`. Only those days count in the analysis.
    public func isJudgeable(_ tag: AutoTag, _ facts: DayFacts) -> Bool {
        switch tag {
        case .highExertion, .restDay, .strength, .longWorkout, .yoga: facts.exertion != nil
        case .lateWorkout: facts.exertion != nil && facts.nextSleepStart != nil
        case .lateBedtime: facts.bedtimeDeltaMinutes != nil
        case .meditation: facts.mindfulMinutes != nil
        }
    }

    public func matches(_ facts: DayFacts) -> [AutoTagMatch] {
        var result: [AutoTagMatch] = []
        if let exertion = facts.exertion {
            if exertion >= config.highExertion { result.append(.init(tag: .highExertion, evidence: .exertion(exertion))) }
            if let sleep = facts.nextSleepStart,
               let late = facts.workouts.filter({ $0.end <= sleep && sleep.timeIntervalSince($0.end) < config.lateWorkoutHours * 3600 })
                .max(by: { $0.end < $1.end }) {
                result.append(.init(tag: .lateWorkout, evidence: .lateWorkout(category: late.category, end: late.end,
                                                                              hoursBeforeSleep: sleep.timeIntervalSince(late.end) / 3600)))
            }
            if exertion < config.restDayMaximumExertion && facts.workouts.isEmpty {
                result.append(.init(tag: .restDay, evidence: .restDay(exertion: exertion)))
            }
            let strength = facts.workouts.filter { $0.category == .strength }
            if !strength.isEmpty { result.append(.init(tag: .strength, evidence: .strength(minutes: strength.map(\.minutes).reduce(0, +)))) }
            if let long = facts.workouts.filter({ $0.minutes >= config.longWorkoutMinutes }).max(by: { $0.minutes < $1.minutes }) {
                result.append(.init(tag: .longWorkout, evidence: .longWorkout(category: long.category, minutes: long.minutes)))
            }
            let yoga = facts.workouts.filter { $0.category == .mobility }
            if !yoga.isEmpty { result.append(.init(tag: .yoga, evidence: .yoga(minutes: yoga.map(\.minutes).reduce(0, +)))) }
        }
        if let delta = facts.bedtimeDeltaMinutes, delta >= config.lateBedtimeMinutes, let start = facts.nextSleepStart {
            result.append(.init(tag: .lateBedtime, evidence: .lateBedtime(start: start, minutesLater: delta)))
        }
        if let minutes = facts.mindfulMinutes, minutes > 0 {
            result.append(.init(tag: .meditation, evidence: .meditation(minutes: minutes)))
        }
        return result
    }
}
