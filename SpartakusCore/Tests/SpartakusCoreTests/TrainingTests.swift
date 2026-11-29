import Foundation
import Testing
@testable import SpartakusCore

@Suite("Training values across sources")
struct TrainingTests {
    let engine = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.utc)
    let day = LocalDate(year: 2026, month: 11, day: 20)
    let bounds = HeartRateBounds(max: 185, resting: 50)

    func recording(
        _ source: DataSource, _ type: ActivityType, _ start: String, _ end: String, km: Double? = nil, kcal: Double? = nil,
        active: TimeInterval? = nil, route: Bool? = nil, indoor: Bool? = nil, at coordinate: (Double, Double)? = nil
    ) -> Workout {
        Workout(
            ref: SourceRef(source: source, recordID: "\(source.rawValue)-\(start)"), activityName: type.label,
            category: type.category, activityType: type,
            start: Fixtures.date("2026-11-20T\(start):00Z"), end: Fixtures.date("2026-11-20T\(end):00Z"),
            energyKcal: kcal, distanceMeters: km.map { $0 * 1000 }, activeDuration: active, hasRoute: route, isIndoor: indoor,
            startLatitude: coordinate?.0, startLongitude: coordinate?.1
        )
    }

    func trainings(_ workouts: [Workout], overrides: [DedupOverride] = []) -> [Training] {
        engine.compute(day: day, workouts: workouts, heartRates: [], overrides: overrides, bounds: bounds).workouts.map(\.training)
    }

    func training(_ workouts: Workout...) -> Training {
        let all = trainings(workouts)
        #expect(all.count == 1)
        return all[0]
    }

    // MARK: Scenarios of the issue

    @Test func lateStartedRecordingDoesNotShortenTheDistance() {
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "11:00", km: 82)
        let lateWatch = recording(.appleWatch, .cycling, "08:20", "11:00", km: 71)

        let ride = training(garmin, lateWatch)

        #expect(ride.distanceMeters == Sourced(82_000, from: .garminViaHealthKit))
    }

    @Test func specificSportWinsOverWorkout() {
        let watch = recording(.appleWatch, .workout, "08:00", "09:30")
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "09:30", km: 40)

        let ride = training(watch, garmin)

        #expect(ride.sport == Sourced(.cycling, from: .garminViaHealthKit))
        #expect(ride.category == .cycling)
        #expect(ride.distanceMeters?.value == 40_000)
    }

    @Test func ouraDistanceWithoutTrackDoesNotCountForARide() {
        let oura = recording(.ouraAPI, .cycling, "08:00", "09:00", km: 25, route: false)

        #expect(training(oura).distanceMeters == nil)
    }

    @Test func ouraDistanceWithTrackCounts() {
        let oura = recording(.ouraViaHealthKit, .running, "08:00", "09:00", km: 10.5, route: true)

        #expect(training(oura).distanceMeters == Sourced(10_500, from: .ouraViaHealthKit))
    }

    // MARK: Distance

    @Test func ouraDistanceWithoutTrackCountsForRunningWalkingAndHiking() {
        for sport in [ActivityType.running, .walking, .hiking] {
            let oura = recording(.ouraAPI, sport, "08:00", "09:00", km: 6)
            #expect(training(oura).distanceMeters?.value == 6_000)
        }
    }

    @Test func ouraDistanceWithoutTrackDoesNotCountForOtherSportsOfTheseCategories() {
        for sport in [ActivityType.climbing, .trackAndField] {
            let oura = recording(.ouraAPI, sport, "08:00", "09:00", km: 6)
            #expect(training(oura).distanceMeters == nil)
        }
    }

    @Test func trackOfOuraViaHealthCountsForOuraViaAPI() {
        let api = recording(.ouraAPI, .cycling, "08:00", "09:00", km: 21)
        let health = recording(.ouraViaHealthKit, .cycling, "08:00", "09:00", route: true)

        #expect(training(api, health).distanceMeters == Sourced(21_000, from: .ouraAPI))
    }

    @Test func candidateWithTrackBeatsHigherPriority() {
        let watch = recording(.appleWatch, .running, "08:00", "09:00", km: 9.6, route: false)
        let garmin = recording(.garminViaHealthKit, .running, "08:00", "09:00", km: 10.1, route: true)

        #expect(training(watch, garmin).distanceMeters == Sourced(10_100, from: .garminViaHealthKit))
    }

    @Test func withoutTracksPriorityDecides() {
        let watch = recording(.appleWatch, .running, "08:00", "09:00", km: 9.6)
        let garmin = recording(.garminViaHealthKit, .running, "08:00", "09:00", km: 10.1)

        #expect(training(watch, garmin).distanceMeters == Sourced(9_600, from: .appleWatch))
    }

    @Test func shortRecordingCountsWhenNoFullOneHasTheValue() {
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "11:00")
        let lateWatch = recording(.appleWatch, .cycling, "08:30", "11:00", km: 65)

        #expect(training(garmin, lateWatch).distanceMeters == Sourced(65_000, from: .appleWatch))
    }

    @Test func indoorDistanceCounts() {
        let virtual = recording(.garminViaHealthKit, .cycling, "18:00", "19:00", km: 30, indoor: true)

        let ride = training(virtual)

        #expect(ride.distanceMeters?.value == 30_000)
        #expect(!ride.isOutdoor)
    }

    @Test func zeroDistanceCountsAsMissing() {
        let watch = recording(.appleWatch, .cycling, "08:00", "09:00", km: 0)
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "09:00", km: 31)

        #expect(training(watch, garmin).distanceMeters?.source == .garminViaHealthKit)
    }

    @Test func twoGarminDevicesTakeTheFullRecording() {
        let first = recording(.garminViaHealthKit, .cycling, "08:00", "08:40", km: 14, kcal: 300)
        let second = recording(.garminViaHealthKit, .cycling, "08:00", "10:00", km: 48, kcal: 1_100)

        let ride = training(first, second)

        #expect(ride.distanceMeters?.value == 48_000)
        #expect(ride.energyKcal?.value == 1_100)
    }

    // MARK: Calories, duration

    @Test func caloriesComeFromTheHighestPriorityCandidate() {
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "11:00", kcal: 1_900)
        let lateWatch = recording(.appleWatch, .cycling, "08:20", "11:00", kcal: 1_500)
        let oura = recording(.ouraAPI, .cycling, "08:05", "11:00", kcal: 2_100)

        #expect(training(garmin, lateWatch, oura).energyKcal == Sourced(1_900, from: .garminViaHealthKit))
    }

    @Test func activeDurationOfTheHighestPriorityMember() {
        let watch = recording(.appleWatch, .running, "08:00", "09:00", active: 3_300)
        let garmin = recording(.garminViaHealthKit, .running, "08:00", "09:00", active: 3_000)

        let run = training(watch, garmin)

        #expect(run.activeDuration == Sourced(3_300, from: .appleWatch))
        #expect(run.duration == 3_300)
    }

    @Test func durationFallsBackToTheSpan() {
        let watch = recording(.appleWatch, .running, "08:10", "09:00")
        let garmin = recording(.garminViaHealthKit, .running, "08:00", "08:55")

        let run = training(watch, garmin)

        #expect(run.activeDuration == nil)
        #expect(run.duration == 3_600)
    }

    // MARK: Sport, outdoors, location

    @Test func onlyWorkoutsStayWorkout() {
        let watch = recording(.appleWatch, .workout, "08:00", "09:00")

        #expect(training(watch).sport == Sourced(.workout, from: .appleWatch))
    }

    @Test func anyTrackMeansOutdoors() {
        let watch = recording(.appleWatch, .cycling, "08:00", "09:00", indoor: true)
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "09:00", route: true)

        #expect(training(watch, garmin).isOutdoor)
    }

    @Test func firstIndoorFlagDecidesWithoutTrack() {
        let watch = recording(.appleWatch, .running, "08:00", "09:00", indoor: true)
        let garmin = recording(.garminViaHealthKit, .running, "08:00", "09:00", indoor: false)

        #expect(!training(watch, garmin).isOutdoor)
    }

    @Test func sportDefaultDecidesWithoutTrackOrFlag() {
        #expect(training(recording(.appleWatch, .hiking, "08:00", "09:00")).isOutdoor)
        #expect(!training(recording(.appleWatch, .yoga, "08:00", "09:00")).isOutdoor)
    }

    @Test func locationOfTheFirstMemberWithCoordinates() {
        let watch = recording(.appleWatch, .cycling, "08:00", "09:00")
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "09:00", at: (52.52, 13.40))
        let oura = recording(.ouraAPI, .cycling, "08:00", "09:00", at: (52.0, 13.0))

        #expect(training(watch, garmin, oura).location == Coordinate(latitude: 52.52, longitude: 13.40))
    }

    // MARK: Whole training

    @Test func effortSpanAndSourcesComeFromTheCluster() {
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "09:00")
        let lateWatch = recording(.appleWatch, .cycling, "08:10", "09:05")
        let minutes = (0..<65).map {
            HeartRateSample(ref: SourceRef(source: .garminViaHealthKit, recordID: "hr\($0)"),
                            timestamp: Fixtures.date("2026-11-20T08:00:00Z").addingTimeInterval(Double($0) * 60), bpm: 140)
        }

        let summary = engine.compute(day: day, workouts: [garmin, lateWatch], heartRates: minutes, overrides: [], bounds: bounds).workouts[0]

        #expect(summary.training.id == summary.cluster.id)
        #expect(summary.training.day == day)
        #expect(summary.training.start == garmin.start)
        #expect(summary.training.end == lateWatch.end)
        #expect(summary.training.effort == summary.exertion.trimp)
        #expect(summary.training.effort > 0)
        #expect(summary.training.sources == [lateWatch.ref, garmin.ref])
    }

    @Test func inputOrderDoesNotMatter() {
        let workouts = [
            recording(.garminViaHealthKit, .cycling, "08:00", "11:00", km: 82, kcal: 1_900, route: true, at: (52.52, 13.4)),
            recording(.appleWatch, .workout, "08:20", "11:00", km: 71, kcal: 1_500, active: 9_000),
            recording(.ouraAPI, .cycling, "08:02", "10:58", km: 80, kcal: 2_000),
        ]

        #expect(trainings(workouts) == trainings(workouts.reversed()))
        #expect(trainings(workouts) == trainings([workouts[1], workouts[2], workouts[0]]))
    }

    @Test func splittingMakesTwoTrainingsWithTheirOwnValues() {
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "11:00", km: 82)
        let lateWatch = recording(.appleWatch, .cycling, "08:20", "11:00", km: 71)

        let split = trainings([garmin, lateWatch], overrides: [.detach(member: garmin.ref, from: [lateWatch.ref])])

        #expect(split.map(\.distanceMeters?.value) == [82_000, 71_000])
    }

    @Test func detailCarriesTheSameTraining() {
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "11:00", km: 82)
        let lateWatch = recording(.appleWatch, .cycling, "08:20", "11:00", km: 71)
        let fromDay = trainings([garmin, lateWatch])[0]

        let detail = engine.workoutDetail(clusterID: fromDay.id, workouts: [garmin, lateWatch], heartRates: [], overrides: [], nights: [])

        #expect(detail?.summary.training == fromDay)
    }

    @Test func trainingSurvivesEncoding() throws {
        let training = training(recording(.garminViaHealthKit, .cycling, "08:00", "09:00", km: 30, kcal: 700, active: 3_400,
                                          route: true, at: (52.52, 13.4)))

        let decoded = try JSONDecoder().decode(Training.self, from: JSONEncoder().encode(training))

        #expect(decoded == training)
    }
}
