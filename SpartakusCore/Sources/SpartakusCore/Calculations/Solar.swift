import Foundation

/// How long the sun is above the horizon during an interval at a place.
public protocol Sunlight: Sendable {
    func sunUp(during interval: DateInterval, at coordinate: Coordinate) -> TimeInterval
}

public enum SunDay: Hashable, Sendable {
    case risesAndSets(sunrise: Date, sunset: Date)
    /// The sun stays above the horizon all day.
    case polarDay
    /// The sun stays below the horizon all day.
    case polarNight
}

/// Sunrise and sunset after NOAA's solar calculator (Meeus), accurate to about a minute outside the polar circles.
/// Twilight doesn't count: the sun is up from the moment its upper rim clears the refracted horizon.
public struct SolarCalculator: Sunlight {
    private static let day: TimeInterval = 86_400
    /// The sun's centre at sunrise: 0.833° below the horizon for refraction and the sun's radius.
    private static let zenith = 90.833

    public init() {}

    public func sun(on day: LocalDate, at coordinate: Coordinate, timeZone: TimeZone) -> SunDay {
        let localNoon = day.startDate(in: timeZone).addingTimeInterval(Self.day / 2)
        switch solarDay(around: localNoon, at: coordinate) {
        case let .up(interval, isPolarDay): return isPolarDay ? .polarDay : .risesAndSets(sunrise: interval.start, sunset: interval.end)
        case .down: return .polarNight
        }
    }

    public func sunUp(during interval: DateInterval, at coordinate: Coordinate) -> TimeInterval {
        var references: [Date] = []
        var reference = interval.start.addingTimeInterval(-Self.day)
        while reference <= interval.end.addingTimeInterval(Self.day) {
            references.append(reference)
            reference = reference.addingTimeInterval(Self.day)
        }
        let upIntervals = references.compactMap { reference -> DateInterval? in
            guard case let .up(up, _) = solarDay(around: reference, at: coordinate) else { return nil }
            return up.intersection(with: interval)
        }
        return upIntervals.merged().map(\.duration).reduce(0, +)
    }

    private enum SolarDay {
        case up(DateInterval, isPolarDay: Bool)
        case down
    }

    /// The solar day whose noon is nearest to `reference`: from sunrise to sunset, or noon ± 12 h in polar day.
    private func solarDay(around reference: Date, at coordinate: Coordinate) -> SolarDay {
        let noon = solarNoon(nearest: reference, longitude: coordinate.longitude)
        guard let halfDay = halfDayLength(at: noon, latitude: coordinate.latitude) else { return .down }
        guard halfDay < Self.day / 2 else {
            // A minute more on each side, so consecutive polar days overlap although their noons drift by seconds.
            return .up(DateInterval(start: noon.addingTimeInterval(-Self.day / 2 - 60), duration: Self.day + 120), isPolarDay: true)
        }
        let sunrise = refined(noon.addingTimeInterval(-halfDay), noon: noon, latitude: coordinate.latitude, sign: -1)
        let sunset = refined(noon.addingTimeInterval(halfDay), noon: noon, latitude: coordinate.latitude, sign: 1)
        return .up(DateInterval(start: sunrise, end: max(sunrise, sunset)), isPolarDay: false)
    }

    /// Recomputes an event with the sun's position at the event's own time instead of at noon.
    private func refined(_ estimate: Date, noon: Date, latitude: Double, sign: Double) -> Date {
        guard let halfDay = halfDayLength(at: estimate, latitude: latitude), halfDay < Self.day / 2 else { return estimate }
        let noonAtEstimate = noon.addingTimeInterval((Self.position(at: noon).equationOfTime - Self.position(at: estimate).equationOfTime) * 60)
        return noonAtEstimate.addingTimeInterval(sign * halfDay)
    }

    private func solarNoon(nearest reference: Date, longitude: Double) -> Date {
        let midnight = (reference.timeIntervalSince1970 / Self.day).rounded(.down) * Self.day
        let minutes = 720 - 4 * longitude - Self.position(at: reference).equationOfTime
        var noon = Date(timeIntervalSince1970: midnight + minutes * 60)
        while noon.timeIntervalSince(reference) > Self.day / 2 { noon.addTimeInterval(-Self.day) }
        while reference.timeIntervalSince(noon) > Self.day / 2 { noon.addTimeInterval(Self.day) }
        let correction = (Self.position(at: reference).equationOfTime - Self.position(at: noon).equationOfTime) * 60
        return noon.addingTimeInterval(correction)
    }

    /// Seconds from noon to sunset; nil in polar night, a full half day or more in polar day.
    private func halfDayLength(at date: Date, latitude: Double) -> TimeInterval? {
        let declination = Self.position(at: date).declination
        let lat = Self.radians(latitude)
        let cosHourAngle = (cos(Self.radians(Self.zenith)) - sin(lat) * sin(declination)) / (cos(lat) * cos(declination))
        if cosHourAngle > 1 { return nil }
        if cosHourAngle < -1 { return Self.day / 2 }
        return Self.degrees(acos(cosHourAngle)) * 4 * 60
    }

    /// The sun's declination (radians) and the equation of time (minutes) at `date`.
    private static func position(at date: Date) -> (declination: Double, equationOfTime: Double) {
        let julianDay = date.timeIntervalSince1970 / day + 2_440_587.5
        let t = (julianDay - 2_451_545) / 36_525
        let meanLongitude = (280.46646 + t * (36_000.76983 + t * 0.0003032)).truncatingRemainder(dividingBy: 360)
        let meanAnomaly = 357.52911 + t * (35_999.05029 - 0.0001537 * t)
        let eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let m = radians(meanAnomaly)
        let center = sin(m) * (1.914602 - t * (0.004817 + 0.000014 * t)) + sin(2 * m) * (0.019993 - 0.000101 * t) + sin(3 * m) * 0.000289
        let omega = radians(125.04 - 1934.136 * t)
        let apparentLongitude = radians(meanLongitude + center - 0.00569 - 0.00478 * sin(omega))
        let meanObliquity = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let obliquity = radians(meanObliquity + 0.00256 * cos(omega))
        let declination = asin(sin(obliquity) * sin(apparentLongitude))

        let y = pow(tan(obliquity / 2), 2)
        let l0 = radians(meanLongitude)
        let equation = y * sin(2 * l0) - 2 * eccentricity * sin(m) + 4 * eccentricity * y * sin(m) * cos(2 * l0)
            - 0.5 * y * y * sin(4 * l0) - 1.25 * eccentricity * eccentricity * sin(2 * m)
        return (declination, 4 * degrees(equation))
    }

    private static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
    private static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
}
