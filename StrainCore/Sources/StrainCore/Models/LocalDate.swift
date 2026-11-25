import Foundation

public struct LocalDate: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init(_ date: Date, in timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: components.year!, month: components.month!, day: components.day!)
    }

    public init?(isoString: String) {
        let parts = isoString.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public func startDate(in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    public func interval(in timeZone: TimeZone) -> DateInterval {
        DateInterval(start: startDate(in: timeZone), end: adding(days: 1).startDate(in: timeZone))
    }

    public func adding(days: Int) -> LocalDate {
        let utc = TimeZone(identifier: "UTC")!
        let shifted = startDate(in: utc).addingTimeInterval(TimeInterval(days) * 86_400)
        return LocalDate(shifted, in: utc)
    }

    public func days(until other: LocalDate) -> Int {
        let utc = TimeZone(identifier: "UTC")!
        return Int(((other.startDate(in: utc).timeIntervalSince(startDate(in: utc))) / 86_400).rounded())
    }

    /// Monday-based start of the week containing this date.
    public var startOfWeek: LocalDate {
        let utc = TimeZone(identifier: "UTC")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let weekday = calendar.component(.weekday, from: startDate(in: utc))
        return adding(days: -((weekday + 5) % 7))
    }

    public static func < (lhs: LocalDate, rhs: LocalDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    public static func range(_ from: LocalDate, through to: LocalDate) -> [LocalDate] {
        guard from <= to else { return [] }
        return (0...from.days(until: to)).map { from.adding(days: $0) }
    }
}
