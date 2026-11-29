import Foundation

/// What the Fitness-Igel has to say on Heute. One moment per state of the day, so that his line and his picture
/// always come from the same decision.
public enum IgelMoment: Hashable, Sendable {
    /// Nothing in the store yet and the first sync is running.
    case warmUp
    /// No night in the last days.
    case welcome
    /// There are nights, but not today's yet.
    case noNightYet
    /// A baseline is forming; the calibration card under him counts the nights.
    case calibrating
    case bedtime(isPast: Bool)
    /// Exertion above the target range.
    case enough
    /// A red day.
    case leaves
    case goalReached
    case restDay
    /// A yellow day with a session still suggested.
    case halfPower
    case greatNight(hours: Double)
    case ready

    /// He turns to bedtime this long before the planned time.
    public static let bedtimeLead: TimeInterval = 3600
    /// Sleep performance from which he praises the night.
    public static let greatNightPerformance = 95.0

    public init(dashboard: Dashboard, now: Date, isSyncing: Bool) {
        if !dashboard.recentNights.contains(where: { $0.night != nil }) {
            self = isSyncing ? .warmUp : .welcome
        } else if let plan = dashboard.sleep?.bedtime, now >= plan.bedtime.addingTimeInterval(-Self.bedtimeLead), now < plan.wake {
            self = .bedtime(isPast: now >= plan.bedtime)
        } else {
            self = Self.ofTheDay(dashboard)
        }
    }

    private static func ofTheDay(_ dashboard: Dashboard) -> IgelMoment {
        switch dashboard.recovery {
        case .noData:
            return .noNightYet
        case .calibrating:
            return .calibrating
        case let .score(score):
            // Without all-day heart rate the day has neither an exertion nor a target.
            if let exertion = dashboard.exertion, let target = dashboard.target, target.isExceeded(by: exertion.exertion) { return .enough }
            switch (score.zone, dashboard.target?.suggestion) {
            case (.red, _): return .leaves
            case (_, .targetReached): return .goalReached
            case (_, .rest), (_, .activeRecovery): return .restDay
            case (.yellow, _): return .halfPower
            case (.green, _):
                if let night = dashboard.night, (dashboard.sleepPerformance ?? 0) >= greatNightPerformance {
                    return .greatNight(hours: night.recovery.sleepDuration / 3600)
                }
                return .ready
            }
        }
    }
}
