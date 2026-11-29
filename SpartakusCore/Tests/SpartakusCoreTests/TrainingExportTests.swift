import Foundation
import Testing
@testable import SpartakusCore

@Suite("Training export for checking the merge rules")
struct TrainingExportTests {
    let engine = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.utc)
    let day = LocalDate(year: 2026, month: 11, day: 20)
    let exportedAt = Fixtures.date("2026-11-28T12:00:00Z")

    func recording(
        _ source: DataSource, _ type: ActivityType, _ start: String, _ end: String, km: Double? = nil, kcal: Double? = nil,
        route: Bool? = nil, indoor: Bool? = nil, bundle: String? = nil
    ) -> Workout {
        Workout(
            ref: SourceRef(source: source, recordID: "\(source.rawValue)-\(start)"), activityName: type.label,
            category: type.category, activityType: type,
            start: Fixtures.date("2026-11-20T\(start):00Z"), end: Fixtures.date("2026-11-20T\(end):00Z"),
            energyKcal: kcal, distanceMeters: km.map { $0 * 1000 }, hasRoute: route, isIndoor: indoor, sourceBundleID: bundle
        )
    }

    func export(_ workouts: [Workout]) -> TrainingExport {
        let trainings = engine.compute(day: day, workouts: workouts, heartRates: [], overrides: [],
                                       bounds: HeartRateBounds(max: 185, resting: 50)).workouts.map(\.training)
        return TrainingExport(trainings: trainings, recordings: workouts, exportedAt: exportedAt, timeZone: Fixtures.utc)
    }

    @Test func everyTrainingCarriesTheRawValuesOfEachSourceAndTheChosenValues() throws {
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "11:00", km: 82, kcal: 2100, route: true,
                               bundle: "com.garmin.connect.mobile")
        let lateWatch = recording(.appleWatch, .cycling, "08:20", "11:00", km: 71, kcal: 1800)

        let entry = try #require(export([garmin, lateWatch]).trainings.first)

        #expect(entry.training.distanceMeters == Sourced(82_000, from: .garminViaHealthKit))
        #expect(entry.recordings.map(\.ref) == [lateWatch.ref.description, garmin.ref.description])
        let raw = try #require(entry.recordings.first { $0.source == .appleWatch })
        #expect(raw.distanceMeters == 71_000)
        #expect(raw.energyKcal == 1800)
        #expect(raw.spanSeconds == 160 * 60)
        #expect(entry.recordings.last?.sourceBundleID == "com.garmin.connect.mobile")
    }

    @Test func eachRecordingSaysWhichValuesWereTakenFromIt() throws {
        let watch = recording(.appleWatch, .workout, "08:00", "09:30", kcal: 700)
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "09:30", km: 40, kcal: 650)

        let entry = try #require(export([watch, garmin]).trainings.first)

        let chosen = Dictionary(uniqueKeysWithValues: entry.recordings.map { ($0.source, Set($0.chosenFor)) })
        #expect(chosen[.garminViaHealthKit] == [.sport, .distanceMeters])
        #expect(chosen[.appleWatch] == [.energyKcal])
    }

    @Test func sourcesThatDisagreeAreNamedPerMeasure() throws {
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "11:00", km: 82, kcal: 2100, route: true)
        let lateWatch = recording(.appleWatch, .workout, "08:20", "11:00", km: 71, kcal: 2080, route: false)

        let entry = try #require(export([garmin, lateWatch]).trainings.first)

        #expect(Set(entry.disagreements) == [.sport, .spanSeconds, .distanceMeters, .hasRoute])
    }

    @Test func aValueOnlySomeSourcesHaveIsADisagreement() throws {
        let garmin = recording(.garminViaHealthKit, .cycling, "08:00", "09:00", km: 30)
        let oura = recording(.ouraAPI, .cycling, "08:00", "09:00")

        let entry = try #require(export([garmin, oura]).trainings.first)

        #expect(entry.disagreements == [.distanceMeters])
    }

    @Test func aTrainingFromOneSourceHasNoDisagreement() throws {
        let entry = try #require(export([recording(.appleWatch, .running, "07:00", "07:45", km: 9)]).trainings.first)

        #expect(entry.disagreements.isEmpty)
    }

    @Test func theSummaryCountsTrainingsWithSeveralSourcesAndThoseThatDisagree() {
        let workouts = [
            recording(.appleWatch, .running, "07:00", "07:45", km: 9),
            recording(.garminViaHealthKit, .cycling, "12:00", "13:00", km: 30),
            recording(.appleWatch, .cycling, "12:00", "13:00", km: 30),
            recording(.garminViaHealthKit, .yoga, "18:00", "19:00"),
            recording(.ouraAPI, .pilates, "18:00", "19:00"),
        ]

        let export = export(workouts)

        #expect(export.trainingCount == 3)
        #expect(export.multiSourceCount == 2)
        #expect(export.disagreeingCount == 1)
    }

    @Test func newestTrainingComesFirst() {
        let export = export([
            recording(.appleWatch, .running, "07:00", "07:45"),
            recording(.appleWatch, .yoga, "18:00", "19:00"),
        ])

        #expect(export.trainings.map(\.training.sport.value) == [.yoga, .running])
    }

    @Test func writesReadableJSONThatDecodesAgain() throws {
        let export = export([recording(.garminViaHealthKit, .cycling, "08:00", "09:00", km: 30),
                             recording(.appleWatch, .cycling, "08:00", "09:00", km: 29)])

        let data = try export.json()

        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("\"exportedAt\" : \"2026-11-28T12:00:00Z\""))
        #expect(text.contains("\"disagreements\""))
        #expect(try TrainingExport.decode(data) == export)
    }
}
