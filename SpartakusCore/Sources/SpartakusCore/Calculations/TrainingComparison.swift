import Foundation

public enum TrainingPeriod: String, CaseIterable, Hashable, Sendable {
    case week
    case month
    case year
    case allTime
}

public enum TrainingMeasure: String, CaseIterable, Hashable, Sendable {
    /// Seconds.
    case duration
    /// TRIMP.
    case effort
    /// Kilocalories.
    case energy
    /// Metres.
    case distance
    case count

    public func value(of training: Training) -> Double {
        switch self {
        case .duration: training.duration
        case .effort: training.effort
        case .energy: training.energyKcal?.value ?? 0
        case .distance: training.distanceMeters?.value ?? 0
        case .count: 1
        }
    }
}

public enum TrainingFilter: Hashable, Sendable {
    case all
    case category(ActivityCategory)
    case sport(ActivityType)

    public func includes(_ training: Training) -> Bool {
        switch self {
        case .all: true
        case let .category(category): training.category == category
        case let .sport(sport): training.sport.value == sport
        }
    }

    /// The categories and sports the trainings have, most trainings first.
    public static func options(for trainings: [Training]) -> (categories: [ActivityCategory], sports: [ActivityType]) {
        let categories = Dictionary(grouping: trainings, by: \.category).mapValues(\.count)
        let sports = Dictionary(grouping: trainings, by: \.sport.value).mapValues(\.count)
        let order = Dictionary(uniqueKeysWithValues: ActivityCategory.allCases.enumerated().map { ($1, $0) })
        return (
            categories.keys.sorted { (-categories[$0]!, order[$0]!) < (-categories[$1]!, order[$1]!) },
            sports.keys.sorted { (-sports[$0]!, $0.rawValue) < (-sports[$1]!, $1.rawValue) }
        )
    }
}

/// The sports with a colour of their own: the user's most frequent ones over all trainings (ties: more time, then
/// key), so a sport keeps its colour on every period, filter and screen. Every other sport shares "Andere".
public struct SportPalette: Hashable, Sendable {
    public static let slotCount = 3
    /// In slot order.
    public let sports: [ActivityType]

    public init(sports: [ActivityType]) {
        self.sports = Array(sports.prefix(Self.slotCount))
    }

    public init(trainings: [Training]) {
        let bySport = Dictionary(grouping: trainings, by: \.sport.value)
        let count = bySport.mapValues(\.count)
        let time = bySport.mapValues { $0.reduce(0) { $0 + $1.duration } }
        self.init(sports: bySport.keys.sorted {
            (-count[$0]!, -time[$0]!, $0.rawValue) < (-count[$1]!, -time[$1]!, $1.rawValue)
        })
    }

    /// The colour slot of a sport, nil for "Andere".
    public func slot(of sport: ActivityType) -> Int? {
        sports.firstIndex(of: sport)
    }
}

/// A period from its first day to its last; `through` is the last day that counts for the totals.
public struct PeriodWindow: Hashable, Sendable {
    public var start: LocalDate
    public var through: LocalDate
    public var end: LocalDate

    public init(start: LocalDate, through: LocalDate, end: LocalDate) {
        self.start = start
        self.through = through
        self.end = end
    }

    public var elapsed: ClosedRange<LocalDate> { start...through }
    public var whole: ClosedRange<LocalDate> { start...end }
}

public struct ComparisonWindows: Hashable, Sendable {
    public var current: PeriodWindow
    /// Nil for all time.
    public var previous: PeriodWindow?
}

extension TrainingPeriod {
    /// The current period up to today against the previous one up to the same day; a day the previous period
    /// lacks (31 March, 29 February) becomes its last day.
    public func windows(today: LocalDate, firstDay: LocalDate?) -> ComparisonWindows {
        switch self {
        case .week:
            let start = today.startOfWeek
            return ComparisonWindows(
                current: PeriodWindow(start: start, through: today, end: start.adding(days: 6)),
                previous: PeriodWindow(start: start.adding(days: -7), through: today.adding(days: -7), end: start.adding(days: -1))
            )
        case .month, .year:
            let months = self == .month ? 1 : 12
            let current = calendarWindow(containing: today)
            let previousStart = current.start.adding(months: -months)
            return ComparisonWindows(
                current: current,
                previous: PeriodWindow(start: previousStart, through: today.adding(months: -months),
                                       end: calendarWindow(containing: previousStart).end)
            )
        case .allTime:
            return ComparisonWindows(current: PeriodWindow(start: min(firstDay ?? today, today), through: today, end: today), previous: nil)
        }
    }

    private func calendarWindow(containing day: LocalDate) -> PeriodWindow {
        if self == .month {
            let start = LocalDate(year: day.year, month: day.month, day: 1)
            return PeriodWindow(start: start, through: day, end: start.adding(months: 1).adding(days: -1))
        }
        return PeriodWindow(start: LocalDate(year: day.year, month: 1, day: 1), through: day, end: LocalDate(year: day.year, month: 12, day: 31))
    }

    /// Where a day of the previous period is drawn in the current one.
    func aligned(_ previousDay: LocalDate) -> LocalDate {
        switch self {
        case .week: previousDay.adding(days: 7)
        case .month: previousDay.adding(months: 1)
        case .year: previousDay.adding(months: 12)
        case .allTime: previousDay
        }
    }
}

public struct MeasureTotal: Hashable, Sendable {
    public enum Change: Hashable, Sendable { case up, down, same }

    public var current: Double
    public var previous: Double?

    public init(current: Double, previous: Double?) {
        self.current = current
        self.previous = previous
    }

    public var change: Change? {
        guard let previous else { return nil }
        return current > previous ? .up : (current < previous ? .down : .same)
    }
}

public struct CumulativePoint: Hashable, Sendable {
    /// For the previous period: the day it is drawn at in the current one.
    public var day: LocalDate
    public var value: Double
}

/// Part of a bar; `sport` nil stands for all sports outside `TrainingComparison.sports` (`otherSports`).
public struct BarSegment: Hashable, Sendable {
    public var sport: ActivityType?
    public var value: Double
}

/// One day (week, month), month (year) or year (all time) of the current period, with the same unit of the
/// previous period beside it.
public struct ComparisonBar: Hashable, Sendable, Identifiable {
    /// Days, months or years since the start of the period.
    public var index: Int
    public var segments: [BarSegment]
    /// Nil for all time.
    public var previous: Double?

    public var id: Int { index }
}

/// The trainings of the current period against the previous one, for one measure and filter.
public struct TrainingComparison: Sendable {
    public let windows: ComparisonWindows
    /// The sports stacked in the bars: those of the palette the period has, in slot order.
    public let sports: [ActivityType]
    /// The period's sports outside the palette, stacked together, largest first. One alone is named, not "Andere".
    public let otherSports: [ActivityType]
    public let cumulative: (current: [CumulativePoint], previous: [CumulativePoint])
    public let bars: [ComparisonBar]
    /// The filtered trainings of the current period up to today, newest first.
    public let trainings: [Training]
    private let previousTrainings: [Training]

    /// `palette` defaults to the one of all trainings, before the filter, so a filter never recolours a sport.
    public init(
        trainings all: [Training], period: TrainingPeriod, measure: TrainingMeasure, filter: TrainingFilter, today: LocalDate,
        palette: SportPalette? = nil
    ) {
        let palette = palette ?? SportPalette(trainings: all)
        let filtered = all.filter(filter.includes)
        let windows = period.windows(today: today, firstDay: filtered.map(\.day).min())
        let current = filtered.filter { windows.current.elapsed.contains($0.day) }
        let previousWhole = windows.previous.map { window in filtered.filter { window.whole.contains($0.day) } } ?? []
        let largest = Self.largestSports(current, measure: measure)
        let sports = palette.sports.filter(largest.contains)

        self.windows = windows
        self.sports = sports
        otherSports = largest.filter { !sports.contains($0) }
        self.trainings = current.sorted { ($0.start, $0.id) > ($1.start, $1.id) }
        previousTrainings = windows.previous.map { window in previousWhole.filter { window.elapsed.contains($0.day) } } ?? []
        cumulative = (
            Self.cumulative(current, days: windows.current.elapsed, measure: measure) { $0 },
            windows.previous.map { Self.cumulative(previousWhole, days: $0.whole, measure: measure, at: period.aligned) } ?? []
        )
        bars = Self.bars(current: current, previous: previousWhole, windows: windows, period: period, measure: measure, sports: sports)
    }

    /// Any measure of the same trainings, for the tiles.
    public func total(_ measure: TrainingMeasure) -> MeasureTotal {
        MeasureTotal(current: Self.sum(trainings, measure), previous: windows.previous.map { _ in Self.sum(previousTrainings, measure) })
    }

    private static func sum(_ trainings: [Training], _ measure: TrainingMeasure) -> Double {
        trainings.reduce(0) { $0 + measure.value(of: $1) }
    }

    private static func largestSports(_ trainings: [Training], measure: TrainingMeasure) -> [ActivityType] {
        let totals = Dictionary(grouping: trainings, by: \.sport.value).mapValues { sum($0, measure) }
        return totals.keys
            .filter { totals[$0]! > 0 }
            .sorted { (-totals[$0]!, $0.rawValue) < (-totals[$1]!, $1.rawValue) }
    }

    private static func cumulative(
        _ trainings: [Training], days: ClosedRange<LocalDate>, measure: TrainingMeasure, at position: (LocalDate) -> LocalDate
    ) -> [CumulativePoint] {
        let perDay = Dictionary(grouping: trainings, by: \.day).mapValues { sum($0, measure) }
        var running = 0.0
        return LocalDate.range(days.lowerBound, through: days.upperBound).map { day in
            running += perDay[day] ?? 0
            return CumulativePoint(day: position(day), value: running)
        }
    }

    private static func bars(
        current: [Training], previous: [Training], windows: ComparisonWindows, period: TrainingPeriod,
        measure: TrainingMeasure, sports: [ActivityType]
    ) -> [ComparisonBar] {
        let currentStart = windows.current.start
        let count = barCount(windows, period: period)
        let currentByBar = Dictionary(grouping: current) { barIndex(of: $0.day, from: currentStart, period: period) }
        let previousByBar = windows.previous.map { window in
            Dictionary(grouping: previous) { barIndex(of: $0.day, from: window.start, period: period) }.mapValues { sum($0, measure) }
        }
        return (0..<count).map { index in
            ComparisonBar(index: index, segments: segments(currentByBar[index] ?? [], measure: measure, sports: sports),
                          previous: previousByBar.map { $0[index] ?? 0 })
        }
    }

    private static func barCount(_ windows: ComparisonWindows, period: TrainingPeriod) -> Int {
        switch period {
        case .week, .month:
            let lengths = [windows.current, windows.previous].compactMap { $0 }.map { $0.start.days(until: $0.end) + 1 }
            return lengths.max() ?? 0
        case .year: return 12
        case .allTime: return windows.current.end.year - windows.current.start.year + 1
        }
    }

    private static func barIndex(of day: LocalDate, from start: LocalDate, period: TrainingPeriod) -> Int {
        switch period {
        case .week, .month: start.days(until: day)
        case .year: day.month - 1
        case .allTime: day.year - start.year
        }
    }

    private static func segments(_ trainings: [Training], measure: TrainingMeasure, sports: [ActivityType]) -> [BarSegment] {
        let bySport = Dictionary(grouping: trainings) { sports.contains($0.sport.value) ? $0.sport.value : nil }.mapValues { sum($0, measure) }
        return (sports.map(Optional.some) + [nil]).compactMap { sport in
            guard let value = bySport[sport], value > 0 else { return nil }
            return BarSegment(sport: sport, value: value)
        }
    }
}

extension LocalDate {
    /// The same day so many months later or earlier; a day the target month lacks becomes its last day.
    public func adding(months: Int) -> LocalDate {
        let total = year * 12 + (month - 1) + months
        let targetYear = Int((Double(total) / 12).rounded(.down)), targetMonth = total - targetYear * 12 + 1
        return LocalDate(year: targetYear, month: targetMonth, day: min(day, Self.daysIn(year: targetYear, month: targetMonth)))
    }

    static func daysIn(year: Int, month: Int) -> Int {
        let first = LocalDate(year: year, month: month, day: 1)
        let next = month == 12 ? LocalDate(year: year + 1, month: 1, day: 1) : LocalDate(year: year, month: month + 1, day: 1)
        return first.days(until: next)
    }
}
