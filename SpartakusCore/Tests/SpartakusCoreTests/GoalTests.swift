import Foundation
import Testing
@testable import SpartakusCore

@Suite("Goals")
struct GoalTests {
    func day(_ iso: String) -> LocalDate { LocalDate(isoString: iso)! }

    func training(_ iso: String, _ sport: ActivityType = .cycling, minutes: Double = 60, effort: Double = 50, km: Double? = nil) -> Training {
        let start = day(iso).startDate(in: Fixtures.utc).addingTimeInterval(8 * 3600)
        return Training(
            id: "\(iso)-\(sport.rawValue)-\(minutes)", day: day(iso), start: start, end: start.addingTimeInterval(minutes * 60),
            sport: Sourced(sport, from: .appleWatch), category: sport.category,
            activeDuration: nil, distanceMeters: km.map { Sourced($0 * 1000, from: .appleWatch) }, energyKcal: nil,
            effort: effort, exertion: 10, averageHeartRate: nil, maxHeartRate: nil, isOutdoor: true, location: nil,
            sources: [SourceRef(source: .appleWatch, recordID: "\(iso)-\(sport.rawValue)")]
        )
    }

    func goal(
        _ measure: GoalMeasure, _ filter: TrainingFilter = .all, _ target: Double, per period: GoalPeriod,
        id: String = "g", modified: TimeInterval = 0, deleted: Bool = false
    ) -> Goal {
        Goal(id: id, measure: measure, filter: filter, target: target, period: period,
             createdAt: Date(timeIntervalSince1970: 0), modifiedAt: Date(timeIntervalSince1970: modified), isDeleted: deleted)
    }

    // MARK: Scenarios of the issue

    @Test func countGoalResetsWhenANewWeekStartsOnMonday() throws {
        let yoga = goal(.count, .sport(.yoga), 3, per: .week)
        let trainings = [training("2026-11-24", .yoga), training("2026-11-26", .yoga), training("2026-11-28", .yoga)]

        let sunday = try #require(GoalProgress(yoga, trainings: trainings, today: day("2026-11-29")))
        let monday = try #require(GoalProgress(yoga, trainings: trainings, today: day("2026-11-30")))

        #expect(sunday.value == 3 && sunday.isReached)
        #expect(monday.value == 0 && monday.target == 3)
        #expect(monday.window == PeriodWindow(start: day("2026-11-30"), through: day("2026-11-30"), end: day("2026-12-06")))
    }

    @Test func indoorKilometresCountForCyclingDistanceGoals() throws {
        let engine = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.utc)
        let virtualRide = Workout(
            ref: SourceRef(source: .garminViaHealthKit, recordID: "v"), activityName: "Virtual Cycling", category: .cycling,
            activityType: .cycling, start: Fixtures.date("2026-11-20T18:00:00Z"), end: Fixtures.date("2026-11-20T19:00:00Z"),
            distanceMeters: 30_000, isIndoor: true
        )
        let trainings = engine.compute(day: day("2026-11-20"), workouts: [virtualRide], heartRates: [], overrides: [],
                                       bounds: HeartRateBounds(max: 185, resting: 50)).workouts.map(\.training)

        let byCategory = try #require(GoalProgress(goal(.distance, .category(.cycling), 15_000_000, per: .year), trainings: trainings, today: day("2026-11-28")))
        let bySport = try #require(GoalProgress(goal(.distance, .sport(.cycling), 40_000, per: .month), trainings: trainings, today: day("2026-11-28")))

        #expect(trainings.first?.isOutdoor == false)
        #expect(byCategory.value == 30_000)
        #expect(bySport.value == 30_000)
    }

    @Test func oldTrainingsCountForGoalsWithTheirEffort() throws {
        let old = training("2019-05-01", .running, effort: 80)
        let effort = goal(.effort, .all, 5000, per: .year)

        let in2019 = try #require(GoalProgress(effort, trainings: [old], today: day("2019-12-31")))
        let in2020 = try #require(GoalProgress(effort, trainings: [old], today: day("2020-03-01")))

        #expect(in2019.value == 80)
        #expect(in2020.value == 0)
        #expect(in2020.previousValue == 80)
    }

    // MARK: Progress

    @Test func yearlyDistanceShowsWhereTheUserShouldBeToday() throws {
        let rides = [training("2026-03-01", km: 6000), training("2026-11-28", km: 5240), training("2025-12-31", km: 9000)]

        let progress = try #require(GoalProgress(goal(.distance, .sport(.cycling), 15_000_000, per: .year), trainings: rides, today: day("2026-11-28")))

        #expect(progress.value == 11_240_000)
        #expect(progress.fraction == 11_240_000.0 / 15_000_000)
        // 28 November is day 332 of 365.
        #expect(abs(progress.expected - 15_000_000 * 332 / 365) < 1e-6)
        #expect(progress.remaining == 3_760_000)
        #expect(progress.daysLeft == 33)
        #expect(progress.previousValue == 9_000_000)
        #expect(!progress.isReached)
    }

    @Test func onlyTrainingsOfTheFilterCount() throws {
        let trainings = [training("2026-11-25", .yoga), training("2026-11-26", .pilates), training("2026-11-27", .cycling)]

        let yoga = try #require(GoalProgress(goal(.count, .sport(.yoga), 3, per: .week), trainings: trainings, today: day("2026-11-28")))
        let mobility = try #require(GoalProgress(goal(.count, .category(.mobility), 3, per: .week), trainings: trainings, today: day("2026-11-28")))
        let all = try #require(GoalProgress(goal(.duration, .all, 5 * 3600, per: .week), trainings: trainings, today: day("2026-11-28")))

        #expect(yoga.value == 1)
        #expect(mobility.value == 2)
        #expect(all.value == 3 * 3600)
    }

    @Test func monthStartsOnTheFirstAndEndsOnItsLastDay() throws {
        let runs = [training("2026-01-31", .running, km: 5), training("2026-02-01", .running, km: 7), training("2026-02-28", .running, km: 3)]
        let monthly = goal(.distance, .sport(.running), 40_000, per: .month)

        let lastDay = try #require(GoalProgress(monthly, trainings: runs, today: day("2026-02-28")))
        let firstDay = try #require(GoalProgress(monthly, trainings: runs, today: day("2026-03-01")))

        #expect(lastDay.window == PeriodWindow(start: day("2026-02-01"), through: day("2026-02-28"), end: day("2026-02-28")))
        #expect(lastDay.value == 10_000 && lastDay.daysLeft == 0 && lastDay.expected == 40_000)
        #expect(lastDay.previousValue == 5000)
        #expect(firstDay.value == 0 && firstDay.daysLeft == 30)
        #expect(firstDay.previousValue == 10_000)
    }

    @Test func yearStartsOnTheFirstOfJanuary() throws {
        let rides = [training("2026-12-31", km: 20), training("2027-01-01", km: 30)]
        let yearly = goal(.distance, .sport(.cycling), 1_000_000, per: .year)

        let newYear = try #require(GoalProgress(yearly, trainings: rides, today: day("2027-01-01")))

        #expect(newYear.value == 30_000)
        #expect(newYear.previousValue == 20_000)
        #expect(newYear.daysLeft == 364)
        #expect(abs(newYear.expected - 1_000_000.0 / 365) < 1e-6)
    }

    @Test func weekSpanningNewYearKeepsItsTrainings() throws {
        let trainings = [training("2026-12-29", .yoga), training("2027-01-02", .yoga)]

        let progress = try #require(GoalProgress(goal(.count, .sport(.yoga), 3, per: .week), trainings: trainings, today: day("2027-01-03")))

        #expect(progress.window.start == day("2026-12-28"))
        #expect(progress.value == 2)
    }

    @Test func dayGoalCountsTodayAndTheDaysOfThisWeekItWasReached() throws {
        let trainings = [training("2026-11-23", minutes: 40), training("2026-11-24", minutes: 20), training("2026-11-26", minutes: 30),
                         training("2026-11-26", .yoga, minutes: 15)]

        let progress = try #require(GoalProgress(goal(.duration, .all, 30 * 60, per: .day), trainings: trainings, today: day("2026-11-26")))

        #expect(progress.value == 45 * 60)
        #expect(progress.expected == 30 * 60)
        #expect(progress.daysLeft == 0)
        #expect(progress.reachedThisWeek == GoalProgress.Reached(reached: 2, of: 4))
    }

    @Test func longerPeriodsHaveNoReachedDays() throws {
        let progress = try #require(GoalProgress(goal(.count, .all, 3, per: .week), trainings: [], today: day("2026-11-26")))

        #expect(progress.reachedThisWeek == nil)
        #expect(progress.fraction == 0)
    }

    @Test func measuresOfNewerVersionsHaveNoProgress() {
        #expect(GoalProgress(goal(GoalMeasure(rawValue: "moonlight"), .all, 30, per: .day), trainings: [], today: day("2026-11-26")) == nil)
    }

    @Test func daylightGoalsCountTheDaysDaylightMinutes() throws {
        let daylight = [day("2026-11-23"): 40.0, day("2026-11-24"): 20, day("2026-11-25"): 35, day("2026-11-26"): 12]
        let rides = [training("2026-11-26", .cycling)]

        let today = try #require(GoalProgress(goal(.daylight, .all, 30, per: .day), trainings: rides, daylight: daylight, today: day("2026-11-26")))
        let week = try #require(GoalProgress(goal(.daylight, .all, 300, per: .week), trainings: rides, daylight: daylight, today: day("2026-11-26")))

        #expect(today.value == 12 && today.remaining == 18)
        #expect(today.reachedThisWeek == GoalProgress.Reached(reached: 2, of: 4))
        #expect(week.value == 107)
    }

    // MARK: Validation

    @Test func distanceGoalsNeedACategoryOrSport() {
        #expect(!goal(.distance, .all, 1000, per: .year).isValid)
        #expect(goal(.distance, .category(.cycling), 1000, per: .year).isValid)
        #expect(goal(.distance, .sport(.running), 1000, per: .year).isValid)
        #expect(goal(.count, .all, 3, per: .week).isValid)
        #expect(!goal(.count, .all, 0, per: .week).isValid)
    }

    @Test func invalidGoalsHaveNoProgress() {
        let trainings = [training("2026-11-26", .cycling, km: 20)]

        #expect(GoalProgress(goal(.duration, .all, 0, per: .week), trainings: trainings, today: day("2026-11-26")) == nil)
        #expect(GoalProgress(goal(.distance, .all, 100_000, per: .week), trainings: trainings, today: day("2026-11-26")) == nil)
    }

    @Test func daylightGoalsHaveNoCategoryOrSport() {
        #expect(goal(.daylight, .all, 30, per: .day).isValid)
        #expect(!goal(.daylight, .category(.cycling), 30, per: .day).isValid)
        #expect(!goal(.daylight, .sport(.running), 30, per: .day).isValid)
    }

    // MARK: Sync

    @Test func mergeKeepsTheLaterChangePerGoalAndIsCommutativeAndIdempotent() {
        let phone = GoalSet([goal(.count, .sport(.yoga), 3, per: .week, id: "yoga", modified: 10),
                             goal(.distance, .sport(.cycling), 15_000_000, per: .year, id: "ride", modified: 30)])
        let mac = GoalSet([goal(.count, .sport(.yoga), 4, per: .week, id: "yoga", modified: 20),
                           goal(.distance, .sport(.cycling), 12_000_000, per: .year, id: "ride", modified: 5),
                           goal(.duration, .all, 3600, per: .day, id: "daily", modified: 1)])

        let merged = GoalSet.merge(phone, mac)

        #expect(merged == GoalSet.merge(mac, phone))
        #expect(GoalSet.merge(merged, merged) == merged)
        #expect(GoalSet.merge(merged, phone) == merged)
        #expect(merged.goal(id: "yoga")?.target == 4)
        #expect(merged.goal(id: "ride")?.target == 15_000_000)
        #expect(merged.active.map(\.id).sorted() == ["daily", "ride", "yoga"])
    }

    @Test func aDeletionIsAMarkerThatWinsOverOlderEdits() {
        let kept = GoalSet([goal(.count, .sport(.yoga), 3, per: .week, id: "yoga", modified: 10)])
        let deleted = GoalSet([goal(.count, .sport(.yoga), 3, per: .week, id: "yoga", modified: 20, deleted: true)])

        let merged = GoalSet.merge(kept, deleted)

        #expect(merged.active.isEmpty)
        #expect(merged.goal(id: "yoga")?.isDeleted == true)
        #expect(GoalSet.merge(deleted, kept) == merged)
    }

    @Test func equalTimestampsResolveTheSameWayOnEveryDevice() {
        let a = GoalSet([goal(.count, .sport(.yoga), 3, per: .week, id: "yoga", modified: 10)])
        let b = GoalSet([goal(.count, .sport(.yoga), 5, per: .week, id: "yoga", modified: 10)])

        #expect(GoalSet.merge(a, b) == GoalSet.merge(b, a))
    }

    @Test func goalsSurviveARoundTripAndUnknownMeasuresAreKept() throws {
        let set = GoalSet([goal(.distance, .sport(.cycling), 15_000_000, per: .year, id: "ride"),
                           goal(.count, .category(.mobility), 3, per: .week, id: "mobility"),
                           goal(GoalMeasure(rawValue: "moonlight"), .all, 30, per: .day, id: "moon")])

        let decoded = try JSONDecoder().decode(GoalSet.self, from: JSONEncoder().encode(set))

        #expect(decoded == set)
        #expect(decoded.goal(id: "moon")?.measure.rawValue == "moonlight")
        #expect(decoded.goal(id: "moon")?.measure.trainingMeasure == nil)
        #expect(GoalSet.merge(decoded, GoalSet()).goal(id: "moon") != nil)
    }

    @Test func unknownSportsAreKept() throws {
        let json = #"[{"id":"x","measure":"count","sport":"futureSport","target":2,"period":"week","createdAt":0,"modifiedAt":0,"isDeleted":false}]"#

        let decoded = try JSONDecoder().decode(GoalSet.self, from: Data(json.utf8))

        #expect(decoded.goal(id: "x")?.filter == .sport(ActivityType(rawValue: "futureSport")))
    }

    @Test func storedGoalsThatCannotBeReadAreNotReplaced() throws {
        let json = #"""
        [{"id":"yoga","measure":"count","sport":"yoga","target":3,"period":"week","createdAt":0,"modifiedAt":0,"isDeleted":false},
         {"id":"q","measure":"count","target":20,"period":"quarter","createdAt":0,"modifiedAt":0,"isDeleted":false}]
        """#
        let readable = try JSONEncoder().encode(GoalSet([goal(.count, .sport(.yoga), 3, per: .week, id: "yoga")]))

        #expect(GoalSet.stored(Data(json.utf8)) == nil)
        #expect(GoalSet.stored(nil) == GoalSet())
        #expect(GoalSet.stored(readable)?.goal(id: "yoga") != nil)
    }
}
