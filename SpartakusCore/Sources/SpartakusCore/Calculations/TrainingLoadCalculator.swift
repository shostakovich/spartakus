import Foundation

public struct DailyLoad: Hashable, Sendable, Codable {
    public var day: LocalDate
    public var trimp: Double

    public init(day: LocalDate, trimp: Double) {
        self.day = day
        self.trimp = trimp
    }
}

public enum ACWRBand: String, Codable, Sendable {
    case low
    case sweetSpot
    case caution
    case high

    public init(ratio: Double) {
        switch ratio {
        case ..<0.8: self = .low
        case 0.8...1.3: self = .sweetSpot
        case 1.3...1.5: self = .caution
        default: self = .high
        }
    }
}

public struct TrainingLoadPoint: Hashable, Sendable {
    public var day: LocalDate
    public var trimp: Double
    /// Fitness: 42-day EWMA of daily TRIMP.
    public var ctl: Double
    /// Fatigue: 7-day EWMA of daily TRIMP.
    public var atl: Double
    /// Form.
    public var tsb: Double { ctl - atl }
    public var acwr: Double?
    public var acwrBand: ACWRBand? { acwr.map(ACWRBand.init(ratio:)) }
}

public struct TrainingLoadConfig: Codable, Sendable, Hashable {
    public var fitnessDays = 42.0
    public var fatigueDays = 7.0
    public var acwrAcuteDays = 7.0
    public var acwrChronicDays = 28.0
    public var minimumHistoryDaysForACWR = 21
    public var minimumChronicLoad = 5.0
    /// Legacy: the weekly load target follows the course now (DECISIONS.md, 12). Still encoded, because older app
    /// versions decode the synced settings strictly.
    public var weeklyProgression = 1.05

    public init() {}
}

public struct WeeklyLoadGoal: Hashable, Sendable {
    /// The target of a week while the fitness is small, before the course.
    public static let minimumLoad = 300.0

    public var weekStart: LocalDate
    public var load: Double
    public var target: Double
    public var progress: Double { target > 0 ? load / target : 0 }
}

public struct TrainingLoadCalculator: Sendable {
    public var config: TrainingLoadConfig

    public init(config: TrainingLoadConfig = .init()) {
        self.config = config
    }

    /// Missing days count as zero load. CTL/ATL use the Banister/Coggan form (λ = 1/N),
    /// ACWR uses the EWMA form from Williams et al. (λ = 2/(N+1)).
    public func series(_ loads: [DailyLoad], through end: LocalDate? = nil) -> [TrainingLoadPoint] {
        let byDay = Dictionary(loads.map { ($0.day, $0.trimp) }, uniquingKeysWith: +)
        guard let first = byDay.keys.min() else { return [] }
        let last = max(end ?? first, byDay.keys.max()!)

        var ctl = 0.0, atl = 0.0, acute = 0.0, chronic = 0.0
        let acuteLambda = 2 / (config.acwrAcuteDays + 1)
        let chronicLambda = 2 / (config.acwrChronicDays + 1)

        return LocalDate.range(first, through: last).enumerated().map { index, day in
            let load = byDay[day] ?? 0
            ctl += (load - ctl) / config.fitnessDays
            atl += (load - atl) / config.fatigueDays
            acute = load * acuteLambda + acute * (1 - acuteLambda)
            chronic = load * chronicLambda + chronic * (1 - chronicLambda)
            let ratio = index + 1 >= config.minimumHistoryDaysForACWR && chronic >= config.minimumChronicLoad ? acute / chronic : nil
            return TrainingLoadPoint(day: day, trimp: load, ctl: ctl, atl: atl, acwr: ratio)
        }
    }

    /// The load the current fitness can carry in a week, scaled by the course.
    public func weeklyGoal(_ points: [TrainingLoadPoint], today: LocalDate, course: Course = .maintain) -> WeeklyLoadGoal {
        let weekStart = today.startOfWeek
        let week = points.filter { $0.day >= weekStart && $0.day <= today }
        let ctlAtWeekStart = points.last { $0.day < weekStart }?.ctl ?? points.first?.ctl ?? 0
        return WeeklyLoadGoal(
            weekStart: weekStart,
            load: week.map(\.trimp).reduce(0, +),
            target: max(ctlAtWeekStart * 7, WeeklyLoadGoal.minimumLoad) * course.factor
        )
    }
}
