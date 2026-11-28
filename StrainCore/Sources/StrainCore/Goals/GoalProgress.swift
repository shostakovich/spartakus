import Foundation

/// Where a goal stands today: the current period up to today, against an even pace to its end.
public struct GoalProgress: Hashable, Sendable {
    public struct Reached: Hashable, Sendable {
        public var reached: Int
        public var of: Int

        public init(reached: Int, of: Int) {
            self.reached = reached
            self.of = of
        }
    }

    public let goal: Goal
    public let window: PeriodWindow
    public let value: Double
    /// What an even pace would have reached by the end of today.
    public let expected: Double
    /// The whole previous period.
    public let previousValue: Double
    /// Days after today until the period ends.
    public let daysLeft: Int
    /// For day goals: on how many days of this week, up to today, the goal was reached.
    public let reachedThisWeek: Reached?

    /// Nil for an invalid goal (e.g. synced from elsewhere) or a measure this version can't compute. `daylight` holds the minutes per day for daylight goals and
    /// needs to cover the current and the previous period.
    public init?(_ goal: Goal, trainings: [Training], daylight: [LocalDate: Double] = [:], today: LocalDate) {
        guard goal.isValid, let perDay = Self.perDay(goal, trainings: trainings, daylight: daylight) else { return nil }
        let window = goal.period.window(containing: today)
        let previous = goal.period.window(containing: window.start.adding(days: -1))
        func total(_ days: ClosedRange<LocalDate>) -> Double {
            perDay.filter { days.contains($0.key) }.values.reduce(0, +)
        }

        self.goal = goal
        self.window = window
        value = total(window.elapsed)
        previousValue = total(previous.whole)
        expected = goal.target * Double(window.start.days(until: today) + 1) / Double(window.start.days(until: window.end) + 1)
        daysLeft = today.days(until: window.end)
        reachedThisWeek = goal.period == .day ? Self.reached(perDay, week: today.startOfWeek...today, target: goal.target) : nil
    }

    public var target: Double { goal.target }
    public var fraction: Double { value / goal.target }
    public var remaining: Double { max(0, goal.target - value) }
    public var isReached: Bool { value >= goal.target }

    private static func perDay(_ goal: Goal, trainings: [Training], daylight: [LocalDate: Double]) -> [LocalDate: Double]? {
        if goal.measure == .daylight { return daylight }
        guard let measure = goal.measure.trainingMeasure else { return nil }
        let matching = trainings.filter(goal.filter.includes)
        return Dictionary(grouping: matching, by: \.day).mapValues { $0.reduce(0) { $0 + measure.value(of: $1) } }
    }

    private static func reached(_ perDay: [LocalDate: Double], week: ClosedRange<LocalDate>, target: Double) -> Reached {
        let days = LocalDate.range(week.lowerBound, through: week.upperBound)
        return Reached(reached: days.filter { (perDay[$0] ?? 0) >= target }.count, of: days.count)
    }
}
