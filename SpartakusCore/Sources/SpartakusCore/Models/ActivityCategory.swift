import Foundation

public enum ActivityCategory: String, Codable, Sendable, CaseIterable, Hashable {
    case running
    case cycling
    case walking
    case hiking
    case swimming
    case rowing
    case strength
    case cardio
    case mobility
    case teamSport
    case racketSport
    case winterSport
    case other

    private static let compatiblePairs: Set<Set<ActivityCategory>> = [
        [.walking, .hiking],
        [.strength, .cardio],
        [.running, .hiking],
    ]

    public func isCompatible(with other: ActivityCategory) -> Bool {
        self == other || self == .other || other == .other
            || Self.compatiblePairs.contains([self, other])
    }

    /// Maps free-form activity names (Oura, Garmin type keys) to a coarse category.
    public static func fromName(_ name: String) -> ActivityCategory {
        let key = name.lowercased().filter(\.isLetter)
        let table: [(ActivityCategory, [String])] = [
            (.cycling, ["cycl", "bik", "ride", "spin"]),
            (.running, ["run", "jog", "track"]),
            (.hiking, ["hik", "trek", "mountaineer"]),
            (.walking, ["walk"]),
            (.swimming, ["swim"]),
            (.rowing, ["row", "kayak", "canoe", "paddl"]),
            (.strength, ["strength", "weight", "functional", "crossfit", "core", "bodyweight"]),
            (.cardio, ["hiit", "elliptical", "stair", "cardio", "aerobic", "dance", "jumprope", "boxing", "kickbox", "martial"]),
            (.mobility, ["yoga", "pilates", "stretch", "mobility", "mindful", "meditat", "flexibility", "barre", "taichi"]),
            (.winterSport, ["ski", "snowboard", "skat", "snowshoe"]),
            (.racketSport, ["tennis", "badminton", "squash", "padel", "pickleball", "tabletennis", "racquet"]),
            (.teamSport, ["soccer", "football", "basketball", "volleyball", "hockey", "handball", "rugby", "baseball", "softball", "cricket"]),
        ]
        for (category, needles) in table where needles.contains(where: key.contains) {
            return category
        }
        return .other
    }
}
