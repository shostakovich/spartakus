import Foundation

/// Where minutes of a day's daylight came from.
public enum DaylightOrigin: Hashable, Sendable {
    /// The Apple Watch's time in daylight.
    case watch
}

public struct DaylightPart: Hashable, Sendable {
    public var origin: DaylightOrigin
    public var minutes: Double

    public init(origin: DaylightOrigin, minutes: Double) {
        self.origin = origin
        self.minutes = minutes
    }
}

/// The daylight of one local day, split by origin. A day without any has no parts.
public struct DaylightDay: Hashable, Sendable {
    public var day: LocalDate
    public var parts: [DaylightPart]

    public init(day: LocalDate, parts: [DaylightPart]) {
        self.day = day
        self.parts = parts
    }

    public var minutes: Double { parts.map(\.minutes).reduce(0, +) }
}

public struct DaylightCalculator: Sendable {
    public init() {}

    public func day(_ day: LocalDate, samples: [DaylightSample]) -> DaylightDay {
        let watch = samples.filter { $0.day == day }.map(\.minutes).reduce(0, +)
        return DaylightDay(day: day, parts: watch > 0 ? [DaylightPart(origin: .watch, minutes: watch)] : [])
    }

    /// `count` days through `last`, oldest first, days without daylight included.
    public func days(endingOn last: LocalDate, count: Int, samples: [DaylightSample]) -> [DaylightDay] {
        let byDay = Dictionary(grouping: samples, by: \.day)
        return LocalDate.range(last.adding(days: -(count - 1)), through: last).map { day($0, samples: byDay[$0] ?? []) }
    }

    public static func average(_ days: [DaylightDay]) -> Double {
        days.isEmpty ? 0 : days.map(\.minutes).reduce(0, +) / Double(days.count)
    }
}
