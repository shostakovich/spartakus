import Foundation
import Testing
@testable import SpartakusCore

/// Which moment the Fitness-Igel picks on Heute. The demo day is green, in its target range, with a night.
@Suite struct IgelMomentTests {
    private let noon = Fixtures.date("2026-11-28T12:30:00+01:00")
    private let base = DemoPipeline().dashboard

    private func moment(now: Date? = nil, isSyncing: Bool = false, _ change: (inout Dashboard) -> Void = { _ in }) -> IgelMoment {
        var dashboard = base
        change(&dashboard)
        return IgelMoment(dashboard: dashboard, now: now ?? noon, isSyncing: isSyncing)
    }

    private static func empty(_ dashboard: inout Dashboard) {
        dashboard.recovery = .noData
        dashboard.night = nil
        dashboard.recentNights = dashboard.recentNights.map { NightRecoverySummary(day: $0.day, night: nil, recovery: .noData) }
    }

    private static func zone(_ zone: RecoveryZone, _ suggestion: TrainingSuggestion) -> (inout Dashboard) -> Void {
        { dashboard in
            guard case var .score(score) = dashboard.recovery else { return }
            score.zone = zone
            dashboard.recovery = .score(score)
            dashboard.target?.suggestion = suggestion
            dashboard.exertion?.exertion = dashboard.target!.range.lowerBound
        }
    }

    @Test func theDemoDayIsGreenWithANight() {
        #expect(base.recovery.score?.zone == .green)
        #expect(base.night != nil)
        #expect(base.sleep?.bedtime != nil)
        #expect(base.exertion != nil)
        #expect(base.target != nil)
    }

    @Test func anEmptyStoreWarmsUpWhileTheFirstSyncRuns() {
        #expect(moment(isSyncing: true, Self.empty) == .warmUp)
    }

    @Test func anEmptyStoreAfterTheSyncIsTheWelcome() {
        #expect(moment(Self.empty) == .welcome)
    }

    @Test func aMorningWithoutTodaysNightIsNotTheWelcome() {
        let result = moment(isSyncing: true) { dashboard in
            dashboard.recovery = .noData
            dashboard.night = nil
        }
        #expect(result == .noNightYet)
    }

    @Test func aFormingBaselineIsCalibration() {
        #expect(moment { $0.recovery = .calibrating(nights: 2, required: 7) } == .calibrating)
    }

    @Test func afterWakeUpTimeItIsNoLongerBedtime() {
        let plan = base.sleep!.bedtime!
        #expect(moment(now: plan.wake.addingTimeInterval(-60), Self.zone(.red, .rest)) == .bedtime(isPast: true))
        #expect(moment(now: plan.wake, Self.zone(.red, .rest)) == .leaves)
    }

    @Test func aRedDayGoesUnderTheLeavesWhateverTheSuggestion() {
        #expect(moment(Self.zone(.red, .targetReached)) == .leaves)
        #expect(moment(Self.zone(.red, .rest)) == .leaves)
    }

    @Test func exertionAboveTheTargetIsEnoughEvenOnAGreenDay() {
        let result = moment { dashboard in
            Self.zone(.green, .targetReached)(&dashboard)
            dashboard.exertion?.exertion = dashboard.target!.range.upperBound + 1
        }
        #expect(result == .enough)
    }

    @Test func aDayWithoutAllDayHeartRateFollowsTheZoneAlone() {
        let withoutExertion: (RecoveryZone) -> (inout Dashboard) -> Void = { zone in
            { dashboard in
                Self.zone(zone, .targetReached)(&dashboard)
                dashboard.exertion = nil
                dashboard.target = nil
            }
        }
        #expect(moment(withoutExertion(.red)) == .leaves)
        #expect(moment(withoutExertion(.yellow)) == .halfPower)
    }

    @Test func aReachedTargetIsTheGoal() {
        #expect(moment(Self.zone(.green, .targetReached)) == .goalReached)
        #expect(moment(Self.zone(.yellow, .targetReached)) == .goalReached)
    }

    @Test func restAndActiveRecoveryAreARestDay() {
        #expect(moment(Self.zone(.green, .rest)) == .restDay)
        #expect(moment(Self.zone(.yellow, .activeRecovery(minutes: 30))) == .restDay)
    }

    @Test func aYellowDayWithASessionIsHalfPower() {
        #expect(moment(Self.zone(.yellow, .zoneSession(minutes: 30, zone: 2))) == .halfPower)
    }

    @Test func aGreenDayAfterAFullNightPraisesTheNight() {
        let result = moment { dashboard in
            Self.zone(.green, .zoneSession(minutes: 45, zone: 3))(&dashboard)
            dashboard.sleepPerformance = 97
        }
        let hours = base.night!.recovery.sleepDuration / 3600
        #expect(result == .greatNight(hours: hours))
    }

    @Test func aGreenDayAfterAShortNightIsSimplyReady() {
        let result = moment { dashboard in
            Self.zone(.green, .zoneSession(minutes: 45, zone: 3))(&dashboard)
            dashboard.sleepPerformance = 80
        }
        #expect(result == .ready)
    }

    @Test func fromAnHourBeforeBedtimeHeTurnsToSleepEvenOnARedDay() {
        let bedtime = base.sleep!.bedtime!.bedtime
        #expect(moment(now: bedtime.addingTimeInterval(-3601), Self.zone(.red, .rest)) == .leaves)
        #expect(moment(now: bedtime.addingTimeInterval(-3600), Self.zone(.red, .rest)) == .bedtime(isPast: false))
        #expect(moment(now: bedtime.addingTimeInterval(-60), Self.zone(.green, .targetReached)) == .bedtime(isPast: false))
        #expect(moment(now: bedtime, Self.zone(.green, .targetReached)) == .bedtime(isPast: true))
    }

    @Test func bedtimeDoesNotReplaceTheWelcome() {
        let bedtime = base.sleep!.bedtime!.bedtime
        #expect(moment(now: bedtime, Self.empty) == .welcome)
    }
}
