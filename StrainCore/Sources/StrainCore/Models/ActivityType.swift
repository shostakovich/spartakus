import Foundation

/// The concrete sport of a recording (Sportart). Keys follow the case names of `HKWorkoutActivityType`;
/// other sources map their names onto the same keys. Not a closed enum: keys of newer versions survive.
public struct ActivityType: RawRepresentable, Codable, Hashable, Comparable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public struct Info: Hashable, Sendable {
        public let label: String
        public let category: ActivityCategory
        public let isOutdoorByDefault: Bool
        public let hasDistance: Bool
    }

    public var info: Info? { Self.catalog[self] }
    public var label: String { info?.label ?? "Workout" }
    public var category: ActivityCategory { info?.category ?? .other }
    public var isOutdoorByDefault: Bool { info?.isOutdoorByDefault ?? false }
    public var hasDistance: Bool { info?.hasDistance ?? false }

    public static func < (lhs: ActivityType, rhs: ActivityType) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The key of a free-form name (Oura, Garmin, labels of older app versions); `.workout` when nothing fits.
    public static func fromName(_ name: String) -> ActivityType {
        let key = normalized(name)
        if let alias = aliases[key] { return alias }
        if let known = byNormalizedKeyOrLabel[key] { return known }
        return generic(for: .fromName(name))
    }

    /// True when the name says the recording was indoors (e.g. Oura's "indoorCycling", Garmin's "virtual_ride").
    public static func isIndoorName(_ name: String) -> Bool? {
        let key = normalized(name)
        return ["indoor", "virtual", "treadmill"].contains(where: key.contains) ? true : nil
    }

    /// The most general key of a category, for names that only reveal the category.
    public static func generic(for category: ActivityCategory) -> ActivityType {
        switch category {
        case .running: .running
        case .cycling: .cycling
        case .walking: .walking
        case .hiking: .hiking
        case .swimming: .swimming
        case .rowing: .rowing
        case .strength: .traditionalStrengthTraining
        case .cardio: .mixedCardio
        case .mobility: .flexibility
        case .winterSport: .snowSports
        case .teamSport, .racketSport, .other: .workout
        }
    }

    private static func normalized(_ name: String) -> String {
        name.lowercased().filter(\.isLetter)
    }

    private static let aliases: [String: ActivityType] = [
        "strengthtraining": .traditionalStrengthTraining, "weighttraining": .traditionalStrengthTraining,
        "weightlifting": .traditionalStrengthTraining,
        "hiit": .highIntensityIntervalTraining, "intervaltraining": .highIntensityIntervalTraining,
        "dance": .socialDance, "dancing": .socialDance,
        "meditation": .mindAndBody, "mindfulness": .mindAndBody,
        "stretching": .flexibility,
        "treadmill": .running,
        "skiing": .downhillSkiing, "alpineskiing": .downhillSkiing, "nordicskiing": .crossCountrySkiing,
        "skating": .skatingSports, "iceskating": .skatingSports, "inlineskating": .skatingSports,
        "stairexercise": .stairClimbing, "stairstepper": .stairClimbing,
        "jumpingrope": .jumpRope, "skipping": .jumpRope,
        "kayaking": .paddleSports, "canoeing": .paddleSports, "paddling": .paddleSports, "standuppaddling": .paddleSports,
        "bouldering": .climbing, "rockclimbing": .climbing,
        "icehockey": .hockey, "fieldhockey": .hockey,
        "surfing": .surfingSports, "triathlon": .swimBikeRun,
        "other": .workout, "unknown": .workout,
    ]

    private static let byNormalizedKeyOrLabel: [String: ActivityType] = {
        var table: [String: ActivityType] = [:]
        for (type, info) in catalog.sorted(by: { $0.key < $1.key }) {
            table[normalized(info.label)] = table[normalized(info.label)] ?? type
        }
        for type in catalog.keys { table[normalized(type.rawValue)] = type }
        return table
    }()
}

// MARK: Catalog

extension ActivityType {
    public static let running = Self(rawValue: "running")
    public static let trackAndField = Self(rawValue: "trackAndField")
    public static let cycling = Self(rawValue: "cycling")
    public static let handCycling = Self(rawValue: "handCycling")
    public static let walking = Self(rawValue: "walking")
    public static let wheelchairWalkPace = Self(rawValue: "wheelchairWalkPace")
    public static let wheelchairRunPace = Self(rawValue: "wheelchairRunPace")
    public static let hiking = Self(rawValue: "hiking")
    public static let climbing = Self(rawValue: "climbing")
    public static let swimming = Self(rawValue: "swimming")
    public static let waterFitness = Self(rawValue: "waterFitness")
    public static let swimBikeRun = Self(rawValue: "swimBikeRun")
    public static let rowing = Self(rawValue: "rowing")
    public static let paddleSports = Self(rawValue: "paddleSports")
    public static let sailing = Self(rawValue: "sailing")
    public static let surfingSports = Self(rawValue: "surfingSports")
    public static let traditionalStrengthTraining = Self(rawValue: "traditionalStrengthTraining")
    public static let functionalStrengthTraining = Self(rawValue: "functionalStrengthTraining")
    public static let coreTraining = Self(rawValue: "coreTraining")
    public static let crossTraining = Self(rawValue: "crossTraining")
    public static let highIntensityIntervalTraining = Self(rawValue: "highIntensityIntervalTraining")
    public static let elliptical = Self(rawValue: "elliptical")
    public static let stairClimbing = Self(rawValue: "stairClimbing")
    public static let stairs = Self(rawValue: "stairs")
    public static let stepTraining = Self(rawValue: "stepTraining")
    public static let mixedCardio = Self(rawValue: "mixedCardio")
    public static let jumpRope = Self(rawValue: "jumpRope")
    public static let kickboxing = Self(rawValue: "kickboxing")
    public static let boxing = Self(rawValue: "boxing")
    public static let martialArts = Self(rawValue: "martialArts")
    public static let cardioDance = Self(rawValue: "cardioDance")
    public static let socialDance = Self(rawValue: "socialDance")
    public static let yoga = Self(rawValue: "yoga")
    public static let pilates = Self(rawValue: "pilates")
    public static let flexibility = Self(rawValue: "flexibility")
    public static let mindAndBody = Self(rawValue: "mindAndBody")
    public static let taiChi = Self(rawValue: "taiChi")
    public static let barre = Self(rawValue: "barre")
    public static let cooldown = Self(rawValue: "cooldown")
    public static let preparationAndRecovery = Self(rawValue: "preparationAndRecovery")
    public static let soccer = Self(rawValue: "soccer")
    public static let americanFootball = Self(rawValue: "americanFootball")
    public static let australianFootball = Self(rawValue: "australianFootball")
    public static let basketball = Self(rawValue: "basketball")
    public static let volleyball = Self(rawValue: "volleyball")
    public static let hockey = Self(rawValue: "hockey")
    public static let handball = Self(rawValue: "handball")
    public static let rugby = Self(rawValue: "rugby")
    public static let baseball = Self(rawValue: "baseball")
    public static let softball = Self(rawValue: "softball")
    public static let cricket = Self(rawValue: "cricket")
    public static let lacrosse = Self(rawValue: "lacrosse")
    public static let discSports = Self(rawValue: "discSports")
    public static let tennis = Self(rawValue: "tennis")
    public static let badminton = Self(rawValue: "badminton")
    public static let squash = Self(rawValue: "squash")
    public static let tableTennis = Self(rawValue: "tableTennis")
    public static let racquetball = Self(rawValue: "racquetball")
    public static let pickleball = Self(rawValue: "pickleball")
    public static let snowSports = Self(rawValue: "snowSports")
    public static let downhillSkiing = Self(rawValue: "downhillSkiing")
    public static let crossCountrySkiing = Self(rawValue: "crossCountrySkiing")
    public static let snowboarding = Self(rawValue: "snowboarding")
    public static let skatingSports = Self(rawValue: "skatingSports")
    public static let archery = Self(rawValue: "archery")
    public static let bowling = Self(rawValue: "bowling")
    public static let curling = Self(rawValue: "curling")
    public static let equestrianSports = Self(rawValue: "equestrianSports")
    public static let fencing = Self(rawValue: "fencing")
    public static let fishing = Self(rawValue: "fishing")
    public static let golf = Self(rawValue: "golf")
    public static let gymnastics = Self(rawValue: "gymnastics")
    public static let hunting = Self(rawValue: "hunting")
    public static let play = Self(rawValue: "play")
    public static let waterPolo = Self(rawValue: "waterPolo")
    public static let waterSports = Self(rawValue: "waterSports")
    public static let wrestling = Self(rawValue: "wrestling")
    public static let fitnessGaming = Self(rawValue: "fitnessGaming")
    public static let underwaterDiving = Self(rawValue: "underwaterDiving")
    public static let transition = Self(rawValue: "transition")
    /// Apple Health's "other": a recording that names no sport.
    public static let workout = Self(rawValue: "workout")

    public static let catalog: [ActivityType: Info] = {
        func info(_ label: String, _ category: ActivityCategory, outdoors: Bool = false, distance: Bool = false) -> Info {
            Info(label: label, category: category, isOutdoorByDefault: outdoors, hasDistance: distance)
        }
        return [
            .running: info("Laufen", .running, outdoors: true, distance: true),
            .trackAndField: info("Leichtathletik", .running, outdoors: true),
            .cycling: info("Radfahren", .cycling, outdoors: true, distance: true),
            .handCycling: info("Handbike", .cycling, outdoors: true, distance: true),
            .walking: info("Gehen", .walking, outdoors: true, distance: true),
            .wheelchairWalkPace: info("Rollstuhl (Gehtempo)", .walking, outdoors: true, distance: true),
            .wheelchairRunPace: info("Rollstuhl (Lauftempo)", .walking, outdoors: true, distance: true),
            .hiking: info("Wandern", .hiking, outdoors: true, distance: true),
            .climbing: info("Klettern", .hiking),
            .swimming: info("Schwimmen", .swimming, distance: true),
            .waterFitness: info("Wassergymnastik", .swimming),
            .swimBikeRun: info("Triathlon", .swimming, outdoors: true, distance: true),
            .rowing: info("Rudern", .rowing, outdoors: true, distance: true),
            .paddleSports: info("Paddeln", .rowing, outdoors: true, distance: true),
            .sailing: info("Segeln", .rowing, outdoors: true, distance: true),
            .surfingSports: info("Surfen", .rowing, outdoors: true),
            .traditionalStrengthTraining: info("Krafttraining", .strength),
            .functionalStrengthTraining: info("Funktionelles Krafttraining", .strength),
            .coreTraining: info("Core-Training", .strength),
            .crossTraining: info("Crosstraining", .strength),
            .highIntensityIntervalTraining: info("HIIT", .cardio),
            .elliptical: info("Crosstrainer", .cardio),
            .stairClimbing: info("Treppensteigen", .cardio),
            .stairs: info("Treppen", .cardio),
            .stepTraining: info("Step-Aerobic", .cardio),
            .mixedCardio: info("Cardio", .cardio),
            .jumpRope: info("Seilspringen", .cardio),
            .kickboxing: info("Kickboxen", .cardio),
            .boxing: info("Boxen", .cardio),
            .martialArts: info("Kampfsport", .cardio),
            .cardioDance: info("Cardio-Tanz", .cardio),
            .socialDance: info("Tanzen", .cardio),
            .yoga: info("Yoga", .mobility),
            .pilates: info("Pilates", .mobility),
            .flexibility: info("Beweglichkeit", .mobility),
            .mindAndBody: info("Körper & Geist", .mobility),
            .taiChi: info("Tai-Chi", .mobility),
            .barre: info("Barre", .mobility),
            .cooldown: info("Cool-down", .mobility),
            .preparationAndRecovery: info("Vorbereitung & Regeneration", .mobility),
            .soccer: info("Fußball", .teamSport, outdoors: true),
            .americanFootball: info("American Football", .teamSport, outdoors: true),
            .australianFootball: info("Australian Football", .teamSport, outdoors: true),
            .basketball: info("Basketball", .teamSport),
            .volleyball: info("Volleyball", .teamSport),
            .hockey: info("Hockey", .teamSport),
            .handball: info("Handball", .teamSport),
            .rugby: info("Rugby", .teamSport, outdoors: true),
            .baseball: info("Baseball", .teamSport, outdoors: true),
            .softball: info("Softball", .teamSport, outdoors: true),
            .cricket: info("Cricket", .teamSport, outdoors: true),
            .lacrosse: info("Lacrosse", .teamSport, outdoors: true),
            .discSports: info("Frisbee", .teamSport, outdoors: true),
            .tennis: info("Tennis", .racketSport, outdoors: true),
            .badminton: info("Badminton", .racketSport),
            .squash: info("Squash", .racketSport),
            .tableTennis: info("Tischtennis", .racketSport),
            .racquetball: info("Racquetball", .racketSport),
            .pickleball: info("Pickleball", .racketSport, outdoors: true),
            .snowSports: info("Wintersport", .winterSport, outdoors: true),
            .downhillSkiing: info("Ski alpin", .winterSport, outdoors: true, distance: true),
            .crossCountrySkiing: info("Langlauf", .winterSport, outdoors: true, distance: true),
            .snowboarding: info("Snowboarden", .winterSport, outdoors: true, distance: true),
            .skatingSports: info("Eislaufen", .winterSport, distance: true),
            .archery: info("Bogenschießen", .other, outdoors: true),
            .bowling: info("Bowling", .other),
            .curling: info("Curling", .other),
            .equestrianSports: info("Reiten", .other, outdoors: true),
            .fencing: info("Fechten", .other),
            .fishing: info("Angeln", .other, outdoors: true),
            .golf: info("Golf", .other, outdoors: true),
            .gymnastics: info("Turnen", .other),
            .hunting: info("Jagen", .other, outdoors: true),
            .play: info("Spielen", .other, outdoors: true),
            .waterPolo: info("Wasserball", .other),
            .waterSports: info("Wassersport", .other, outdoors: true),
            .wrestling: info("Ringen", .other),
            .fitnessGaming: info("Fitness-Spiele", .other),
            .underwaterDiving: info("Tauchen", .other, outdoors: true),
            .transition: info("Wechsel", .other),
            .workout: info("Workout", .other),
        ]
    }()
}
