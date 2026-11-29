import Foundation
import Testing
@testable import SpartakusCore

@Suite("Comparing trainings with the previous period")
struct TrainingComparisonTests {
    func day(_ iso: String) -> LocalDate { LocalDate(isoString: iso)! }

    func training(
        _ iso: String, _ sport: ActivityType = .cycling, minutes: Double = 60, effort: Double = 50,
        kcal: Double? = 500, km: Double? = nil
    ) -> Training {
        let start = day(iso).startDate(in: Fixtures.utc).addingTimeInterval(8 * 3600)
        return Training(
            id: "\(iso)-\(sport.rawValue)-\(minutes)", day: day(iso), start: start, end: start.addingTimeInterval(minutes * 60),
            sport: Sourced(sport, from: .appleWatch), category: sport.category,
            activeDuration: nil, distanceMeters: km.map { Sourced($0 * 1000, from: .appleWatch) },
            energyKcal: kcal.map { Sourced($0, from: .appleWatch) },
            effort: effort, exertion: 10, averageHeartRate: nil, maxHeartRate: nil, isOutdoor: true, location: nil,
            sources: [SourceRef(source: .appleWatch, recordID: "\(iso)-\(sport.rawValue)")]
        )
    }

    func comparison(
        _ trainings: [Training], period: TrainingPeriod, today: String, measure: TrainingMeasure = .duration,
        filter: TrainingFilter = .all
    ) -> TrainingComparison {
        TrainingComparison(trainings: trainings, period: period, measure: measure, filter: filter, today: day(today))
    }

    // MARK: Periods

    @Test func yearIsComparedWithLastYearUpToTheSameDay() {
        let windows = TrainingPeriod.year.windows(today: day("2026-11-28"), firstDay: nil)

        #expect(windows.current == PeriodWindow(start: day("2026-01-01"), through: day("2026-11-28"), end: day("2026-12-31")))
        #expect(windows.previous == PeriodWindow(start: day("2025-01-01"), through: day("2025-11-28"), end: day("2025-12-31")))
    }

    @Test func leapDayIsComparedUpToTheLastDayOfFebruary() {
        let windows = TrainingPeriod.year.windows(today: day("2028-02-29"), firstDay: nil)

        #expect(windows.previous?.through == day("2027-02-28"))
    }

    @Test func dayAfterALeapDayComparesTheSameDate() {
        let windows = TrainingPeriod.year.windows(today: day("2029-03-01"), firstDay: nil)

        #expect(windows.previous == PeriodWindow(start: day("2028-01-01"), through: day("2028-03-01"), end: day("2028-12-31")))
    }

    @Test func monthEndIsComparedUpToTheShorterPreviousMonthsEnd() {
        let windows = TrainingPeriod.month.windows(today: day("2026-03-31"), firstDay: nil)

        #expect(windows.current == PeriodWindow(start: day("2026-03-01"), through: day("2026-03-31"), end: day("2026-03-31")))
        #expect(windows.previous == PeriodWindow(start: day("2026-02-01"), through: day("2026-02-28"), end: day("2026-02-28")))
    }

    @Test func februaryInALeapYearHas29Days() {
        let windows = TrainingPeriod.month.windows(today: day("2028-03-30"), firstDay: nil)

        #expect(windows.previous == PeriodWindow(start: day("2028-02-01"), through: day("2028-02-29"), end: day("2028-02-29")))
    }

    @Test func januaryIsComparedWithDecemberOfTheYearBefore() {
        let windows = TrainingPeriod.month.windows(today: day("2027-01-15"), firstDay: nil)

        #expect(windows.previous == PeriodWindow(start: day("2026-12-01"), through: day("2026-12-15"), end: day("2026-12-31")))
    }

    @Test func weekSpanningNewYearStartsOnMonday() {
        // 1 January 2027 is a Friday.
        let windows = TrainingPeriod.week.windows(today: day("2027-01-01"), firstDay: nil)

        #expect(windows.current == PeriodWindow(start: day("2026-12-28"), through: day("2027-01-01"), end: day("2027-01-03")))
        #expect(windows.previous == PeriodWindow(start: day("2026-12-21"), through: day("2026-12-25"), end: day("2026-12-27")))
    }

    @Test func allTimeStartsAtTheFirstTrainingAndHasNoPreviousPeriod() {
        let windows = TrainingPeriod.allTime.windows(today: day("2026-11-28"), firstDay: day("2017-04-02"))

        #expect(windows.current == PeriodWindow(start: day("2017-04-02"), through: day("2026-11-28"), end: day("2026-11-28")))
        #expect(windows.previous == nil)
    }

    // MARK: Totals

    @Test func comparingWithThePreviousPeriod() {
        // Given today is 28 November 2026 and the period is Year
        let trainings = [
            training("2026-01-01", km: 40), training("2026-11-28", km: 82), training("2026-11-29", km: 99),
            training("2025-01-01", km: 30), training("2025-11-28", km: 20), training("2025-11-29", km: 77),
            training("2024-12-31", km: 55),
        ]

        let result = comparison(trainings, period: .year, today: "2026-11-28", measure: .distance)

        // Then 2026 until 28 November is compared with 2025 until 28 November
        #expect(result.total(.distance) == MeasureTotal(current: 122_000, previous: 50_000))
        #expect(result.total(.count) == MeasureTotal(current: 2, previous: 2))
    }

    @Test func everyMeasureIsSummed() {
        let trainings = [
            training("2026-11-23", .yoga, minutes: 45, effort: 18, kcal: 120, km: nil),
            training("2026-11-24", .cycling, minutes: 90, effort: 96, kcal: nil, km: 38),
        ]

        let result = comparison(trainings, period: .week, today: "2026-11-28")

        #expect(result.total(.duration).current == 135 * 60)
        #expect(result.total(.effort).current == 114)
        #expect(result.total(.energy).current == 120)
        #expect(result.total(.distance).current == 38_000)
        #expect(result.total(.count).current == 2)
    }

    @Test func emptyPreviousPeriodCountsAsZero() {
        let result = comparison([training("2026-11-27")], period: .week, today: "2026-11-28")

        #expect(result.total(.duration) == MeasureTotal(current: 3600, previous: 0))
        #expect(result.total(.duration).change == .up)
        #expect(result.cumulative.previous.allSatisfy { $0.value == 0 })
    }

    @Test func allTimeHasNoPreviousTotal() {
        let result = comparison([training("2019-05-01"), training("2026-11-27")], period: .allTime, today: "2026-11-28")

        #expect(result.total(.count) == MeasureTotal(current: 2, previous: nil))
        #expect(result.total(.count).change == nil)
    }

    @Test func changeSaysWhetherTheCurrentPeriodIsAhead() {
        #expect(MeasureTotal(current: 5, previous: 3).change == .up)
        #expect(MeasureTotal(current: 3, previous: 5).change == .down)
        #expect(MeasureTotal(current: 3, previous: 3).change == .same)
    }

    @Test func filterNarrowsToACategoryOrASport() {
        let trainings = [training("2026-11-23", .yoga), training("2026-11-24", .pilates), training("2026-11-25", .cycling)]

        #expect(comparison(trainings, period: .week, today: "2026-11-28", filter: .category(.mobility)).total(.count).current == 2)
        #expect(comparison(trainings, period: .week, today: "2026-11-28", filter: .sport(.yoga)).total(.count).current == 1)
    }

    @Test func historyListsTheFilteredTrainingsOfTheCurrentPeriodNewestFirst() {
        let trainings = [training("2026-11-23", .yoga), training("2026-11-25", .yoga), training("2026-11-24", .cycling),
                         training("2026-11-16", .yoga)]

        let result = comparison(trainings, period: .week, today: "2026-11-28", filter: .sport(.yoga))

        #expect(result.trainings.map(\.day) == [day("2026-11-25"), day("2026-11-23")])
    }

    // MARK: Cumulative line

    @Test func cumulativeLineRunsToTodayAndThePreviousOneThroughItsWholePeriod() {
        let trainings = [training("2026-11-24", minutes: 60), training("2026-11-26", minutes: 30),
                         training("2026-11-17", minutes: 45), training("2026-11-22", minutes: 15)]

        let result = comparison(trainings, period: .week, today: "2026-11-26")

        #expect(result.cumulative.current.map(\.day) == LocalDate.range(day("2026-11-23"), through: day("2026-11-26")))
        #expect(result.cumulative.current.map(\.value) == [0, 3600, 3600, 5400])
        #expect(result.cumulative.previous.map(\.day) == LocalDate.range(day("2026-11-23"), through: day("2026-11-29")))
        #expect(result.cumulative.previous.map(\.value) == [0, 2700, 2700, 2700, 2700, 2700, 3600])
    }

    @Test func previousYearsLeapDayIsDrawnOnTheLastDayOfFebruary() {
        let result = comparison([training("2028-02-29")], period: .year, today: "2029-03-02")

        let february = result.cumulative.previous.filter { $0.day == day("2029-02-28") }
        #expect(february.map(\.value) == [0, 3600])
    }

    // MARK: Bars

    @Test func barsOfAYearAreMonthsStackedBySportWithThePreviousYearBeside() {
        let trainings = [
            training("2026-01-05", .cycling, minutes: 60), training("2026-01-06", .yoga, minutes: 30),
            training("2025-01-10", .running, minutes: 20), training("2025-12-24", .running, minutes: 40),
        ]

        let result = comparison(trainings, period: .year, today: "2026-11-28")

        #expect(result.bars.count == 12)
        #expect(result.bars[0].segments == [BarSegment(sport: .cycling, value: 3600), BarSegment(sport: .yoga, value: 1800)])
        #expect(result.bars[0].previous == 1200)
        #expect(result.bars[11].segments.isEmpty)
        #expect(result.bars[11].previous == 2400)
    }

    @Test func barsOfAMonthAreDaysAndCoverTheLongerOfBothMonths() {
        let trainings = [training("2026-02-28", minutes: 10), training("2026-01-31", minutes: 20)]

        let result = comparison(trainings, period: .month, today: "2026-02-28")

        #expect(result.bars.count == 31)
        #expect(result.bars[27].segments == [BarSegment(sport: .cycling, value: 600)])
        #expect(result.bars[30].segments.isEmpty)
        #expect(result.bars[30].previous == 1200)
    }

    @Test func barsOfAllTimeAreYearsWithoutPrevious() {
        let result = comparison([training("2024-06-01"), training("2026-03-01")], period: .allTime, today: "2026-11-28")

        #expect(result.bars.map(\.index) == [0, 1, 2])
        #expect(result.bars.map { $0.segments.map(\.value).reduce(0, +) } == [3600, 0, 3600])
        #expect(result.bars.allSatisfy { $0.previous == nil })
    }

    @Test func smallSportsAreStackedAsOthers() {
        let sports: [ActivityType] = [.cycling, .running, .yoga, .swimming, .rowing, .hiking]
        let trainings = sports.enumerated().map { index, sport in training("2026-11-23", sport, minutes: Double(60 - index)) }

        let result = comparison(trainings, period: .week, today: "2026-11-28")

        #expect(result.sports == [.cycling, .running, .yoga])
        #expect(result.otherSports == [.swimming, .rowing, .hiking])
        #expect(result.bars[0].segments.map(\.sport) == [.cycling, .running, .yoga, nil])
        #expect(result.bars[0].segments.last?.value == Double(57 + 56 + 55) * 60)
    }

    // MARK: Sport colours

    @Test func paletteTakesTheMostFrequentSportsOverAllTrainings() {
        let trainings = [training("2026-01-05", .yoga), training("2026-01-06", .yoga), training("2026-01-07", .yoga),
                         training("2026-02-02", .running), training("2026-02-03", .running),
                         training("2026-03-02", .cycling, minutes: 120), training("2026-03-03", .swimming, minutes: 30)]

        let palette = SportPalette(trainings: trainings)

        #expect(palette.sports == [.yoga, .running, .cycling])
        #expect(palette.slot(of: .cycling) == 2)
        #expect(palette.slot(of: .swimming) == nil)
    }

    @Test func aSportKeepsItsSlotWhateverThePeriodShows() {
        // Yoga is the most frequent sport overall, but this week only cycling happened.
        let trainings = [training("2026-10-05", .yoga), training("2026-10-06", .yoga), training("2026-11-24", .cycling)]

        let result = comparison(trainings, period: .week, today: "2026-11-28")

        #expect(result.sports == [.cycling])
        #expect(SportPalette(trainings: trainings).slot(of: .cycling) == 1)
    }

    @Test func equalSportsAreOrderedByTheirKey() {
        let trainings = [training("2026-11-23", .yoga), training("2026-11-24", .cycling)]

        #expect(SportPalette(trainings: trainings).sports == [.cycling, .yoga])
    }

    @Test func theGivenPaletteDecidesWhichSportsAreStacked() {
        // Over all trainings yoga has no slot, though it is the largest sport of this week.
        let palette = SportPalette(sports: [.cycling, .running, .rowing])
        let trainings = [training("2026-11-23", .yoga, minutes: 90), training("2026-11-24", .cycling, minutes: 30)]

        let result = TrainingComparison(trainings: trainings, period: .week, measure: .duration, filter: .all,
                                        today: day("2026-11-28"), palette: palette)

        #expect(result.sports == [.cycling])
        #expect(result.otherSports == [.yoga])
        #expect(result.bars[0].segments.map(\.sport) == [nil])
        #expect(result.bars[1].segments.map(\.sport) == [.cycling])
    }

    @Test func aFilteredSportOutsideThePaletteIsNamedNotOther() {
        let trainings = [training("2026-11-23", .cycling), training("2026-11-23", .running), training("2026-11-24", .cycling),
                         training("2026-11-24", .running), training("2026-11-25", .traditionalStrengthTraining), training("2026-11-26", .yoga)]

        let result = comparison(trainings, period: .week, today: "2026-11-28", filter: .sport(.yoga))

        #expect(result.sports.isEmpty)
        #expect(result.otherSports == [.yoga])
        #expect(result.bars.flatMap(\.segments).map(\.sport) == [nil])
    }

    // MARK: Filter options

    @Test func filterOptionsListTheCategoriesAndSportsMostUsedFirst() {
        let trainings = [training("2026-11-23", .yoga), training("2026-11-24", .yoga), training("2026-11-25", .pilates),
                         training("2026-11-26", .cycling)]

        let options = TrainingFilter.options(for: trainings)

        #expect(options.categories == [.mobility, .cycling])
        #expect(options.sports == [.yoga, .cycling, .pilates])
    }
}
