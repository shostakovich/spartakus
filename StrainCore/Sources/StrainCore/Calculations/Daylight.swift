import Foundation

/// Where minutes of a day's daylight came from.
public enum DaylightOrigin: Hashable, Sendable {
    /// The Apple Watch's time in daylight outside outdoor trainings.
    case watch
    /// An outdoor training: its minutes between sunrise and sunset, or the watch's minutes during it if more.
    case training(DaylightTraining)
}

/// The training a part of the daylight came from, as the card names it.
public struct DaylightTraining: Hashable, Sendable {
    public var id: String
    public var sport: ActivityType
    public var start: Date
    public var end: Date

    public init(id: String, sport: ActivityType, start: Date, end: Date) {
        self.id = id
        self.sport = sport
        self.start = start
        self.end = end
    }
}

extension Training {
    public var daylightTraining: DaylightTraining {
        DaylightTraining(id: id, sport: sport.value, start: start, end: end)
    }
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

/// A day's daylight: the watch's minutes outside outdoor trainings, plus per outdoor training the larger of the
/// watch's minutes during it and its minutes between sunrise and sunset at its location.
public struct DaylightCalculator: Sendable {
    public var timeZone: TimeZone
    public var sunlight: any Sunlight

    public init(timeZone: TimeZone = .current, sunlight: any Sunlight = SolarCalculator()) {
        self.timeZone = timeZone
        self.sunlight = sunlight
    }

    /// `trainings` may reach beyond the day: they also locate trainings without a location of their own.
    public func day(_ day: LocalDate, samples: [DaylightSample], trainings: [Training] = []) -> DaylightDay {
        self.day(day, samples: samples.filter { $0.day == day }, trainings: trainings.filter { $0.day == day },
                 locator: TrainingLocator(trainings: trainings, timeZone: timeZone))
    }

    /// `count` days through `last`, oldest first, days without daylight included.
    public func days(endingOn last: LocalDate, count: Int, samples: [DaylightSample], trainings: [Training] = []) -> [DaylightDay] {
        days(from: last.adding(days: -(count - 1)), through: last, samples: samples, trainings: trainings)
    }

    public func days(from first: LocalDate, through last: LocalDate, samples: [DaylightSample], trainings: [Training] = []) -> [DaylightDay] {
        let samplesByDay = Dictionary(grouping: samples, by: \.day)
        let trainingsByDay = Dictionary(grouping: trainings, by: \.day)
        let locator = TrainingLocator(trainings: trainings, timeZone: timeZone)
        return LocalDate.range(first, through: last).map {
            day($0, samples: samplesByDay[$0] ?? [], trainings: trainingsByDay[$0] ?? [], locator: locator)
        }
    }

    public static func average(_ days: [DaylightDay]) -> Double {
        days.isEmpty ? 0 : days.map(\.minutes).reduce(0, +) / Double(days.count)
    }

    private func day(_ day: LocalDate, samples: [DaylightSample], trainings: [Training], locator: TrainingLocator) -> DaylightDay {
        let outdoor = trainings.filter(\.isOutdoor).sorted { $0.start < $1.start }
        var watchInside = 0.0
        var trainingParts: [DaylightPart] = []
        // A training overlapping an earlier one only counts the part after it.
        var coveredUntil = Date.distantPast
        for training in outdoor {
            let start = max(training.start, coveredUntil)
            let interval = DateInterval(start: start, end: max(start, training.end))
            coveredUntil = max(coveredUntil, training.end)
            let watch = Self.watchMinutes(samples, during: interval)
            let sun = sunlight.sunUp(during: interval, at: locator.location(of: training)) / 60
            watchInside += watch
            let minutes = max(watch, sun)
            if minutes > 0 { trainingParts.append(DaylightPart(origin: .training(training.daylightTraining), minutes: minutes)) }
        }
        let watchOutside = max(0, samples.map(\.minutes).reduce(0, +) - watchInside)
        let watchPart = watchOutside > 0 ? [DaylightPart(origin: .watch, minutes: watchOutside)] : []
        return DaylightDay(day: day, parts: watchPart + trainingParts)
    }

    /// The watch's minutes inside the interval, a sample's minutes spread evenly over its own interval.
    private static func watchMinutes(_ samples: [DaylightSample], during interval: DateInterval) -> Double {
        samples.reduce(0) { total, sample in
            let length = sample.end.timeIntervalSince(sample.start)
            guard length > 0 else {
                return total + (sample.start >= interval.start && sample.start < interval.end ? sample.minutes : 0)
            }
            let overlap = min(sample.end, interval.end).timeIntervalSince(max(sample.start, interval.start))
            return total + sample.minutes * max(0, overlap) / length
        }
    }
}

/// Where a training took place: its route's start; without one the nearest training in time with one;
/// otherwise a reference point of the time zone.
public struct TrainingLocator: Sendable {
    /// A location from further away in time says less about where the user was than the time zone does.
    public static let maxDistance: TimeInterval = 90 * 86_400

    private let located: [(start: Date, location: Coordinate)]
    private let timeZone: TimeZone

    public init(trainings: [Training], timeZone: TimeZone) {
        located = trainings.compactMap { training in training.location.map { (training.start, $0) } }
        self.timeZone = timeZone
    }

    public func location(of training: Training) -> Coordinate {
        if let own = training.location { return own }
        let nearest = located
            .map { (distance: abs($0.start.timeIntervalSince(training.start)), location: $0.location) }
            .filter { $0.distance <= Self.maxDistance }
            .min { $0.distance < $1.distance }
        return nearest?.location ?? TimeZoneReference.coordinate(of: timeZone, at: training.start)
    }
}

/// A representative point of a time zone: a city for common zones, otherwise the longitude of the standard
/// offset and a latitude for the zone's region.
public enum TimeZoneReference {
    private static let cities: [String: Coordinate] = [
        "Europe/Berlin": Coordinate(latitude: 52.52, longitude: 13.40),
        "Europe/Vienna": Coordinate(latitude: 48.21, longitude: 16.37),
        "Europe/Zurich": Coordinate(latitude: 47.38, longitude: 8.54),
        "Europe/Amsterdam": Coordinate(latitude: 52.37, longitude: 4.90),
        "Europe/Paris": Coordinate(latitude: 48.86, longitude: 2.35),
        "Europe/London": Coordinate(latitude: 51.51, longitude: -0.13),
        "Europe/Madrid": Coordinate(latitude: 40.42, longitude: -3.70),
        "Europe/Rome": Coordinate(latitude: 41.90, longitude: 12.50),
        "Europe/Copenhagen": Coordinate(latitude: 55.68, longitude: 12.57),
        "Europe/Stockholm": Coordinate(latitude: 59.33, longitude: 18.07),
        "Europe/Oslo": Coordinate(latitude: 59.91, longitude: 10.75),
        "Europe/Warsaw": Coordinate(latitude: 52.23, longitude: 21.01),
        "Europe/Prague": Coordinate(latitude: 50.08, longitude: 14.44),
        "America/New_York": Coordinate(latitude: 40.71, longitude: -74.01),
        "America/Chicago": Coordinate(latitude: 41.88, longitude: -87.63),
        "America/Denver": Coordinate(latitude: 39.74, longitude: -104.99),
        "America/Los_Angeles": Coordinate(latitude: 34.05, longitude: -118.24),
        "Asia/Tokyo": Coordinate(latitude: 35.68, longitude: 139.69),
        "Australia/Sydney": Coordinate(latitude: -33.87, longitude: 151.21),
    ]

    private static let regionLatitudes: [String: Double] = [
        "Europe": 50, "America": 35, "Asia": 30, "Africa": 5, "Australia": -30, "Pacific": -10, "Atlantic": 35,
        "Indian": -10, "Arctic": 75, "Antarctica": -75,
    ]

    public static func coordinate(of timeZone: TimeZone, at date: Date) -> Coordinate {
        if let city = cities[timeZone.identifier] { return city }
        let standardOffset = TimeInterval(timeZone.secondsFromGMT(for: date)) - timeZone.daylightSavingTimeOffset(for: date)
        let region = timeZone.identifier.split(separator: "/").first.map(String.init) ?? ""
        return Coordinate(latitude: regionLatitudes[region] ?? 45, longitude: standardOffset / 3600 * 15)
    }
}
