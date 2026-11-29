import Foundation
import Testing
@testable import SpartakusCore

@Suite("Sport keys")
struct ActivityTypeTests {
    @Test func catalogCoversEveryCategory() {
        let covered = Set(ActivityType.catalog.keys.map(\.category))

        #expect(covered == Set(ActivityCategory.allCases))
        for category in ActivityCategory.allCases {
            #expect(ActivityType.generic(for: category).category == category || ActivityType.generic(for: category) == .workout)
        }
    }

    @Test func ouraNamesMapToTheKeysOfAppleHealthTypes() {
        #expect(ActivityType.fromName("cycling") == .cycling)
        #expect(ActivityType.fromName("indoorCycling") == .cycling)
        #expect(ActivityType.fromName("strength_training") == .traditionalStrengthTraining)
        #expect(ActivityType.fromName("strengthTraining") == .traditionalStrengthTraining)
        #expect(ActivityType.fromName("hiit") == .highIntensityIntervalTraining)
        #expect(ActivityType.fromName("table_tennis") == .tableTennis)
        #expect(ActivityType.fromName("yoga") == .yoga)
        #expect(ActivityType.fromName("pilates") == .pilates)
        #expect(ActivityType.fromName("meditation") == .mindAndBody)
        #expect(ActivityType.fromName("treadmill") == .running)
        #expect(ActivityType.fromName("trailRunning") == .running)
        #expect(ActivityType.fromName("kayaking") == .paddleSports)
    }

    @Test func garminKeysAndOlderGermanLabelsMapToo() {
        #expect(ActivityType.fromName("road_biking") == .cycling)
        #expect(ActivityType.fromName("virtual_ride") == .cycling)
        #expect(ActivityType.fromName("Radfahren") == .cycling)
        #expect(ActivityType.fromName("Krafttraining") == .traditionalStrengthTraining)
        #expect(ActivityType.fromName("Workout") == .workout)
        #expect(ActivityType.fromName("housework") == .workout)
    }

    @Test func pilatesIsMobilityButNotYoga() {
        #expect(ActivityType.pilates.category == .mobility)
        #expect(ActivityType.yoga.category == .mobility)
        #expect(ActivityType.pilates != .yoga)
    }

    @Test func catalogKnowsOutdoorsAndDistance() {
        #expect(ActivityType.cycling.isOutdoorByDefault && ActivityType.cycling.hasDistance)
        #expect(!ActivityType.yoga.isOutdoorByDefault && !ActivityType.yoga.hasDistance)
        #expect(!ActivityType.swimming.isOutdoorByDefault && ActivityType.swimming.hasDistance)
        #expect(ActivityType.cycling.label == "Radfahren")
    }

    @Test func keysFromNewerVersionsAreKept() throws {
        let decoded = try JSONDecoder().decode([ActivityType].self, from: Data(#"["cycling","paragliding"]"#.utf8))

        #expect(decoded == [.cycling, ActivityType(rawValue: "paragliding")])
        #expect(decoded[1].info == nil)
        #expect(decoded[1].category == .other)
        #expect(decoded[1].label == "Workout")
        #expect(String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self) == #"["cycling","paragliding"]"#)
    }

    @Test func namesHintAtIndoorRecordings() {
        #expect(ActivityType.isIndoorName("indoorCycling") == true)
        #expect(ActivityType.isIndoorName("virtual_ride") == true)
        #expect(ActivityType.isIndoorName("treadmill_running") == true)
        #expect(ActivityType.isIndoorName("cycling") == nil)
    }
}

@Suite("Recording facts")
struct WorkoutFactsTests {
    @Test func olderRecordsDecodeWithoutFacts() throws {
        let json = #"{"ref":{"source":"appleWatch","recordID":"w"},"activityName":"Radfahren","category":"cycling","start":0,"end":3600}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970

        let workout = try decoder.decode(Workout.self, from: Data(json.utf8))

        #expect(workout.activityType == nil)
        #expect(workout.activeDuration == nil && workout.hasRoute == nil && workout.isIndoor == nil)
        #expect(workout.startLatitude == nil && workout.startLongitude == nil)
        #expect(workout.sport == .cycling)
    }

    @Test func factsRoundTripWithStartRoundedToTwoDecimals() throws {
        let workout = Workout(
            ref: SourceRef(source: .appleWatch, recordID: "w"), activityName: "Radfahren", activityType: .cycling,
            start: Fixtures.date("2026-11-25T07:00:00Z"), end: Fixtures.date("2026-11-25T08:00:00Z"),
            activeDuration: 3300, hasRoute: true, isIndoor: false, startLatitude: 52.51634, startLongitude: 13.37771
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970

        let decoded = try decoder.decode(Workout.self, from: encoder.encode(workout))

        #expect(decoded == workout)
        #expect(decoded.startLatitude == 52.52)
        #expect(decoded.startLongitude == 13.38)
        #expect(decoded.sport == .cycling)
    }

    @Test func ouraWorkoutsCarryTheirSportAndIndoorHint() {
        let workouts = OuraMapper.workouts([
            OuraWorkout(id: "a", activity: "indoorCycling", startDatetime: "2026-11-20T08:00:00+01:00", endDatetime: "2026-11-20T09:00:00+01:00"),
            OuraWorkout(id: "b", activity: "running", startDatetime: "2026-11-20T18:00:00+01:00", endDatetime: "2026-11-20T18:30:00+01:00"),
        ])

        #expect(workouts.map(\.activityType) == [.cycling, .running])
        #expect(workouts.map(\.isIndoor) == [true, nil])
        #expect(workouts.map(\.category) == [.cycling, .running])
    }
}
