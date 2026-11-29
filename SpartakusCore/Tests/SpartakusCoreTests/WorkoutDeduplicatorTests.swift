import Foundation
import Testing
@testable import SpartakusCore

@Suite("Workout deduplication")
struct WorkoutDeduplicatorTests {
    let dedup = WorkoutDeduplicator()

    @Test func mergesSameRideFromThreeSources() {
        let garmin = Fixtures.workout(.garminViaHealthKit, "g1", "cycling", "2026-11-20T08:00:00Z", "2026-11-20T09:30:00Z")
        let watch = Fixtures.workout(.appleWatch, "w1", "Outdoor Cycle", "2026-11-20T08:01:30Z", "2026-11-20T09:29:00Z")
        let oura = Fixtures.workout(.ouraAPI, "o1", "cycling", "2026-11-20T08:05:00Z", "2026-11-20T09:20:00Z")

        let clusters = dedup.deduplicate([oura, garmin, watch])

        #expect(clusters.count == 1)
        #expect(clusters[0].primary.ref == watch.ref)
        #expect(clusters[0].sources == [.appleWatch, .garminViaHealthKit, .ouraAPI])
    }

    @Test func garminAPIBeatsEverySource() {
        let api = Fixtures.workout(.garminAPI, "a1", "road_biking", "2026-11-20T08:00:00Z", "2026-11-20T09:30:00Z")
        let watch = Fixtures.workout(.appleWatch, "w1", "cycling", "2026-11-20T08:00:00Z", "2026-11-20T09:30:00Z")
        let ouraHK = Fixtures.workout(.ouraViaHealthKit, "ohk", "cycling", "2026-11-20T08:02:00Z", "2026-11-20T09:28:00Z")

        let clusters = dedup.deduplicate([ouraHK, watch, api])

        #expect(clusters.count == 1)
        #expect(clusters[0].primary.ref == api.ref)
        #expect(clusters[0].members.count == 3)
    }

    @Test func backToBackWorkoutsStaySeparate() {
        let run = Fixtures.workout(.appleWatch, "w1", "running", "2026-11-20T07:00:00Z", "2026-11-20T07:30:00Z")
        let strength = Fixtures.workout(.ouraAPI, "o1", "strength_training", "2026-11-20T07:30:00Z", "2026-11-20T08:15:00Z")
        let cooldown = Fixtures.workout(.ouraAPI, "o2", "running", "2026-11-20T07:31:00Z", "2026-11-20T07:35:00Z")

        let clusters = dedup.deduplicate([run, strength, cooldown])

        #expect(clusters.count == 3)
    }

    @Test func shortTouchingWorkoutsWithinToleranceDoNotMergeWithoutOverlap() {
        let first = Fixtures.workout(.appleWatch, "w1", "running", "2026-11-20T07:00:00Z", "2026-11-20T07:04:00Z")
        let second = Fixtures.workout(.ouraAPI, "o1", "running", "2026-11-20T07:04:00Z", "2026-11-20T07:08:00Z")

        #expect(dedup.deduplicate([first, second]).count == 2)
    }

    @Test func longRideKeepsShortOuraWalkSeparate() {
        let ride = Fixtures.workout(.garminViaHealthKit, "g1", "cycling", "2026-11-20T08:00:00Z", "2026-11-20T11:00:00Z")
        let walk = Fixtures.workout(.ouraAPI, "o1", "walking", "2026-11-20T09:10:00Z", "2026-11-20T09:25:00Z")
        let unknown = Fixtures.workout(.ouraAPI, "o2", "other", "2026-11-20T10:00:00Z", "2026-11-20T10:15:00Z")

        let clusters = dedup.deduplicate([ride, walk, unknown])

        #expect(clusters.count == 3)
    }

    @Test func unknownTypeMergesWhenTimesMatch() {
        let watch = Fixtures.workout(.appleWatch, "w1", "cycling", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")
        let oura = Fixtures.workout(.ouraAPI, "o1", "unknown", "2026-11-20T08:03:00Z", "2026-11-20T09:04:00Z")

        #expect(dedup.deduplicate([watch, oura]).count == 1)
    }

    @Test func incompatibleTypesNeverMerge() {
        let swim = Fixtures.workout(.appleWatch, "w1", "swimming", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")
        let ride = Fixtures.workout(.ouraAPI, "o1", "cycling", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")

        #expect(dedup.deduplicate([swim, ride]).count == 2)
    }

    @Test(arguments: [
        ("2026-11-20T08:20:00Z", "2026-11-20T09:20:00Z", true),   // 40/80 = 0.5
        ("2026-11-20T08:25:00Z", "2026-11-20T09:25:00Z", false),  // 35/85 < 0.5
        ("2026-11-20T08:04:00Z", "2026-11-20T08:56:00Z", true),   // endpoints within 5 min
        ("2026-11-20T08:00:00Z", "2026-11-20T08:20:00Z", true),   // 20/60, but stopped early: fully contained
    ])
    func partialOverlapThreshold(start: String, end: String, merges: Bool) {
        let watch = Fixtures.workout(.appleWatch, "w1", "running", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")
        let oura = Fixtures.workout(.ouraAPI, "o1", "running", start, end)

        #expect(dedup.deduplicate([watch, oura]).count == (merges ? 1 : 2))
    }

    @Test func timeZoneLabelsDoNotAffectMatching() {
        let watch = Fixtures.workout(.appleWatch, "w1", "running", "2026-11-20T08:00:00+01:00", "2026-11-20T09:00:00+01:00", timeZone: "Europe/Berlin")
        let oura = Fixtures.workout(.ouraAPI, "o1", "running", "2026-11-20T02:01:00-05:00", "2026-11-20T03:00:00-05:00", timeZone: "America/New_York")

        let clusters = dedup.deduplicate([watch, oura])

        #expect(clusters.count == 1)
        #expect(clusters[0].primary.localDay(fallback: Fixtures.utc) == LocalDate(year: 2026, month: 11, day: 20))
    }

    @Test func workoutAcrossDaylightSavingSwitchMerges() {
        let watch = Fixtures.workout(.appleWatch, "w1", "running", "2026-10-25T01:30:00+02:00", "2026-10-25T02:30:00+01:00", timeZone: "Europe/Berlin")
        let oura = Fixtures.workout(.ouraAPI, "o1", "running", "2026-10-24T23:31:00Z", "2026-10-25T01:29:00Z")

        #expect(watch.duration == 7200)
        #expect(dedup.deduplicate([watch, oura]).count == 1)
    }

    @Test func parallelDevicesWithLateStartedWatchAndDuplicatedGarminMergeIntoOneRide() {
        let garmin = Fixtures.workout(.garminViaHealthKit, "g1", "cycling", "2026-11-25T15:21:00+01:00", "2026-11-25T16:05:00+01:00")
        let garminCopy = Fixtures.workout(.garminViaHealthKit, "g2", "cycling", "2026-11-25T15:21:00+01:00", "2026-11-25T16:05:00+01:00")
        let lateWatch = Fixtures.workout(.appleWatch, "w1", "cycling", "2026-11-25T15:43:00+01:00", "2026-11-25T16:06:00+01:00")
        let oura = Fixtures.workout(.ouraAPI, "o1", "other", "2026-11-25T13:54:00+01:00", "2026-11-25T14:08:00+01:00")
        let ouraHK = Fixtures.workout(.ouraViaHealthKit, "ohk", "other", "2026-11-25T13:54:00+01:00", "2026-11-25T14:08:00+01:00")
        let run = Fixtures.workout(.appleWatch, "w2", "running", "2026-11-25T16:18:00+01:00", "2026-11-25T16:32:00+01:00")
        let yoga = Fixtures.workout(.appleWatch, "w3", "yoga", "2026-11-25T20:14:00+01:00", "2026-11-25T20:26:00+01:00")

        let clusters = dedup.deduplicate([garmin, garminCopy, lateWatch, oura, ouraHK, run, yoga])

        #expect(clusters.count == 4)
        let ride = clusters[1]
        #expect(ride.members.count == 3)
        #expect(ride.primary.ref == lateWatch.ref)
        #expect(ride.start == garmin.start)
        #expect(ride.end == lateWatch.end)
        #expect(ride.duration == 45 * 60)
    }

    @Test func twoDevicesOfTheSameSourceMerge() {
        let watch = Fixtures.workout(.garminViaHealthKit, "g1", "running", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")
        let band = Fixtures.workout(.garminViaHealthKit, "g2", "running", "2026-11-20T08:03:00Z", "2026-11-20T09:02:00Z")

        #expect(dedup.deduplicate([watch, band]).count == 1)
    }

    @Test func sameSourceBackToBackStaysSeparate() {
        let first = Fixtures.workout(.appleWatch, "w1", "running", "2026-11-20T08:00:00Z", "2026-11-20T08:30:00Z")
        let second = Fixtures.workout(.appleWatch, "w2", "running", "2026-11-20T08:30:00Z", "2026-11-20T09:00:00Z")

        #expect(dedup.deduplicate([first, second]).count == 2)
    }

    @Test func shortSameActivityInsideLongOneMerges() {
        let ride = Fixtures.workout(.garminViaHealthKit, "g1", "cycling", "2026-11-20T08:00:00Z", "2026-11-20T11:00:00Z")
        let ouraRide = Fixtures.workout(.ouraAPI, "o1", "cycling", "2026-11-20T09:00:00Z", "2026-11-20T09:20:00Z")

        let clusters = dedup.deduplicate([ride, ouraRide])

        #expect(clusters.count == 1)
        #expect(clusters[0].duration == 3 * 3600)
    }

    @Test func containmentNeedsTheSameCategoryNotJustACompatibleOne() {
        let hike = Fixtures.workout(.appleWatch, "w1", "hiking", "2026-11-20T08:00:00Z", "2026-11-20T11:00:00Z")
        let walk = Fixtures.workout(.ouraAPI, "o1", "walking", "2026-11-20T09:00:00Z", "2026-11-20T09:20:00Z")

        #expect(dedup.deduplicate([hike, walk]).count == 2)
    }

    @Test func partlyContainedRecordingBelowThresholdStaysSeparate() {
        let ride = Fixtures.workout(.garminViaHealthKit, "g1", "cycling", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")
        let overhanging = Fixtures.workout(.appleWatch, "w1", "cycling", "2026-11-20T08:50:00Z", "2026-11-20T09:20:00Z")

        #expect(dedup.deduplicate([ride, overhanging]).count == 2)
    }

    @Test func duplicateRefsCollapse() {
        let workout = Fixtures.workout(.ouraAPI, "o1", "running", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")

        #expect(dedup.deduplicate([workout, workout]).count == 1)
    }

    @Test func noChainingThroughMiddleRecord() {
        let watch = Fixtures.workout(.appleWatch, "w1", "running", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")
        let oura = Fixtures.workout(.ouraAPI, "o1", "running", "2026-11-20T08:20:00Z", "2026-11-20T09:20:00Z")
        let ouraHK = Fixtures.workout(.ouraViaHealthKit, "ohk", "running", "2026-11-20T08:40:00Z", "2026-11-20T09:40:00Z")

        let clusters = dedup.deduplicate([watch, oura, ouraHK])

        #expect(clusters.map(\.members.count) == [2, 1])
        #expect(clusters[0].memberRefs == [watch.ref, oura.ref])
    }

    @Test func candidateJoinsBestOverlappingCluster() {
        let morning = Fixtures.workout(.appleWatch, "w1", "running", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")
        let later = Fixtures.workout(.garminViaHealthKit, "g1", "running", "2026-11-20T08:40:00Z", "2026-11-20T09:40:00Z")
        let oura = Fixtures.workout(.ouraAPI, "o1", "running", "2026-11-20T08:35:00Z", "2026-11-20T09:38:00Z")

        let clusters = dedup.deduplicate([morning, later, oura])

        #expect(clusters.count == 2)
        #expect(clusters[1].memberRefs == [later.ref, oura.ref])
    }

    @Test func isDeterministicRegardlessOfInputOrder() {
        let workouts = [
            Fixtures.workout(.appleWatch, "w1", "running", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z"),
            Fixtures.workout(.ouraAPI, "o1", "running", "2026-11-20T08:02:00Z", "2026-11-20T09:01:00Z"),
            Fixtures.workout(.ouraViaHealthKit, "ohk", "running", "2026-11-20T08:02:00Z", "2026-11-20T09:01:00Z"),
            Fixtures.workout(.garminViaHealthKit, "g1", "cycling", "2026-11-20T17:00:00Z", "2026-11-20T18:00:00Z"),
            Fixtures.workout(.ouraAPI, "o2", "cycling", "2026-11-20T17:00:00Z", "2026-11-20T18:00:00Z"),
            Fixtures.workout(.ouraAPI, "o3", "walking", "2026-11-20T12:00:00Z", "2026-11-20T12:20:00Z"),
        ]
        let expected = dedup.deduplicate(workouts)

        var generator = SeededGenerator(seed: 42)
        for _ in 0..<50 {
            #expect(dedup.deduplicate(workouts.shuffled(using: &generator)) == expected)
        }
        #expect(dedup.deduplicate(expected.flatMap(\.members)) == expected)
    }

    @Test func savedPriorityGainsNewSourcesAtTheEnd() throws {
        let saved = Data(#"{"order":["ouraAPI","appleWatch","retiredSource"]}"#.utf8)

        let priority = try JSONDecoder().decode(SourcePriority.self, from: saved)

        #expect(Array(priority.order.prefix(2)) == [.ouraAPI, .appleWatch])
        #expect(Set(priority.order) == Set(DataSource.allCases))
    }

    @Test func respectsConfiguredPriority() {
        let config = WorkoutDedupConfig(priority: SourcePriority([.ouraAPI, .appleWatch]))
        let watch = Fixtures.workout(.appleWatch, "w1", "running", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")
        let oura = Fixtures.workout(.ouraAPI, "o1", "running", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")

        let clusters = WorkoutDeduplicator(config: config).deduplicate([watch, oura])

        #expect(clusters[0].primary.ref == oura.ref)
    }
}

@Suite("Workout deduplication with manual overrides")
struct WorkoutOverrideTests {
    let dedup = WorkoutDeduplicator()
    let watch = Fixtures.workout(.appleWatch, "w1", "running", "2026-11-20T08:00:00Z", "2026-11-20T09:00:00Z")
    let oura = Fixtures.workout(.ouraAPI, "o1", "running", "2026-11-20T08:02:00Z", "2026-11-20T09:00:00Z")
    let ouraHK = Fixtures.workout(.ouraViaHealthKit, "ohk", "running", "2026-11-20T08:02:00Z", "2026-11-20T09:00:00Z")

    @Test func detachSplitsMemberAndSurvivesResync() {
        let overrides = [DedupOverride.detach(member: oura.ref, from: [watch.ref, ouraHK.ref])]

        let clusters = dedup.deduplicate([watch, oura, ouraHK], overrides: overrides)
        let resynced = dedup.deduplicate([ouraHK, oura, watch], overrides: overrides)

        #expect(clusters.count == 2)
        #expect(clusters.contains { $0.memberRefs == [watch.ref, ouraHK.ref] })
        #expect(clusters.contains { $0.memberRefs == [oura.ref] })
        #expect(resynced == clusters)
    }

    @Test func detachedMemberStaysApartWhenHigherPrioritySourceArrives() {
        let overrides = [DedupOverride.detach(member: oura.ref, from: [watch.ref])]
        let garmin = Fixtures.workout(.garminAPI, "a1", "running", "2026-11-20T08:02:00Z", "2026-11-20T09:01:00Z")

        let clusters = dedup.deduplicate([watch, oura, garmin], overrides: overrides)

        #expect(clusters.count == 2)
        #expect(clusters.contains { $0.memberRefs == [garmin.ref, watch.ref] })
        #expect(clusters.contains { $0.memberRefs == [oura.ref] })
    }

    @Test func manualMergeJoinsUnrelatedWorkoutsAndKeepsPriority() {
        let walk = Fixtures.workout(.ouraAPI, "o9", "walking", "2026-11-20T09:05:00Z", "2026-11-20T09:20:00Z")

        let clusters = dedup.deduplicate([watch, walk], overrides: [.merge([walk.ref, watch.ref])])

        #expect(clusters.count == 1)
        #expect(clusters[0].isManual)
        #expect(clusters[0].primary.ref == watch.ref)
    }

    @Test func manualMergeAcceptsNewMatchingSourceOnResync() {
        let walk = Fixtures.workout(.ouraAPI, "o9", "walking", "2026-11-20T09:05:00Z", "2026-11-20T09:20:00Z")
        let overrides = [DedupOverride.merge([walk.ref, watch.ref])]

        let clusters = dedup.deduplicate([watch, walk, ouraHK], overrides: overrides)

        #expect(clusters.count == 1)
        #expect(clusters[0].memberRefs == [watch.ref, walk.ref, ouraHK.ref])
    }

    @Test func mergeAfterDetachRestoresCluster() {
        let overrides: [DedupOverride] = [
            .detach(member: oura.ref, from: [watch.ref]),
            .merge([watch.ref, oura.ref]),
        ]

        let clusters = dedup.deduplicate([watch, oura], overrides: overrides)

        #expect(clusters.count == 1)
    }

    @Test func detachAfterManualMergeRemovesMember() {
        let walk = Fixtures.workout(.ouraAPI, "o9", "walking", "2026-11-20T09:05:00Z", "2026-11-20T09:20:00Z")
        let overrides: [DedupOverride] = [
            .merge([watch.ref, walk.ref]),
            .detach(member: walk.ref, from: [watch.ref]),
        ]

        #expect(dedup.deduplicate([watch, walk], overrides: overrides).count == 2)
    }

    @Test func overrideForDeletedRecordIsIgnored() {
        let gone = SourceRef(source: .garminAPI, recordID: "deleted")

        let clusters = dedup.deduplicate([watch, oura], overrides: [.merge([gone, oura.ref])])

        #expect(clusters.count == 1)
        #expect(clusters[0].members.count == 2)
    }
}

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}
