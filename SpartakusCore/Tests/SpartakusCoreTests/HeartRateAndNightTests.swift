import Foundation
import Testing
@testable import SpartakusCore

@Suite("Heart rate deduplication")
struct HeartRateDeduplicatorTests {
    let dedup = HeartRateDeduplicator()

    @Test func usesOnlyHighestPrioritySourcePerMinute() {
        let samples = [
            Fixtures.hr(.ouraAPI, "o1", "2026-11-20T08:00:10Z", 70),
            Fixtures.hr(.appleWatch, "w1", "2026-11-20T08:00:20Z", 72),
            Fixtures.hr(.appleWatch, "w2", "2026-11-20T08:00:40Z", 74),
            Fixtures.hr(.ouraViaHealthKit, "ohk", "2026-11-20T08:00:30Z", 70),
        ]

        let minutes = dedup.deduplicate(samples)

        #expect(minutes.count == 1)
        #expect(minutes[0].source == .appleWatch)
        #expect(minutes[0].bpm == 73)
    }

    @Test func fallsBackToLowerPrioritySourceWhenHigherHasNoData() {
        let samples = [
            Fixtures.hr(.appleWatch, "w1", "2026-11-20T08:00:20Z", 72),
            Fixtures.hr(.ouraAPI, "o1", "2026-11-20T08:01:10Z", 68),
        ]

        let minutes = dedup.deduplicate(samples)

        #expect(minutes.map(\.source) == [.appleWatch, .ouraAPI])
    }

    @Test func prefersWorkoutHeartRateOfRecordingDeviceOverAllDayHeartRate() {
        let samples = [
            Fixtures.hr(.appleWatch, "w1", "2026-11-20T08:10:00Z", 90),
            Fixtures.hr(.garminViaHealthKit, "g1", "2026-11-20T08:10:05Z", 150),
            Fixtures.hr(.garminViaHealthKit, "g2", "2026-11-20T08:10:10Z", 152),
            Fixtures.hr(.appleWatch, "w2", "2026-11-20T09:30:00Z", 80),
            Fixtures.hr(.garminViaHealthKit, "g3", "2026-11-20T09:30:05Z", 85),
        ]
        let ride = WorkoutWindow(source: .garminViaHealthKit, interval: DateInterval(start: Fixtures.date("2026-11-20T08:00:00Z"), end: Fixtures.date("2026-11-20T09:00:00Z")))

        let minutes = dedup.deduplicate(samples, workoutWindows: [ride])

        #expect(minutes.map(\.source) == [.garminViaHealthKit, .appleWatch])
        #expect(minutes[0].bpm == 151)
        #expect(minutes[0].isWorkout)
    }

    @Test func explicitWorkoutContextWins() {
        let samples = [
            Fixtures.hr(.appleWatch, "w1", "2026-11-20T08:10:00Z", 90),
            Fixtures.hr(.ouraAPI, "o1", "2026-11-20T08:10:10Z", 140, .workout),
        ]

        #expect(dedup.deduplicate(samples).first?.source == .ouraAPI)
    }

    @Test func neverCountsTheSameRecordTwiceAndDropsImplausibleValues() {
        let sample = Fixtures.hr(.appleWatch, "w1", "2026-11-20T08:10:00Z", 90)
        let spike = Fixtures.hr(.appleWatch, "w2", "2026-11-20T08:11:00Z", 400)

        let minutes = dedup.deduplicate([sample, sample, spike])

        #expect(minutes.count == 1)
    }

    @Test func isDeterministic() {
        var samples: [HeartRateSample] = []
        for minute in 0..<30 {
            let iso = String(format: "2026-11-20T08:%02d:15Z", minute)
            samples.append(Fixtures.hr(.appleWatch, "w\(minute)", iso, 100 + Double(minute)))
            samples.append(Fixtures.hr(.ouraAPI, "o\(minute)", iso, 90))
            samples.append(Fixtures.hr(.ouraViaHealthKit, "h\(minute)", iso, 95))
        }
        let expected = dedup.deduplicate(samples)
        var generator = SeededGenerator(seed: 7)

        #expect(dedup.deduplicate(samples.shuffled(using: &generator)) == expected)
        #expect(expected.allSatisfy { $0.source == .appleWatch })
    }
}

@Suite("Nightly recovery resolution")
struct NightlyRecoveryResolverTests {
    let resolver = NightlyRecoveryResolver()

    @Test func ouraIsPrimaryAndHealthKitFillsGaps() {
        let oura = Fixtures.night(.ouraAPI, "2026-11-20", hrv: 55, lowestHR: nil)
        var watch = Fixtures.night(.appleWatch, "2026-11-20", hrv: 40, metric: .sdnn, lowestHR: 48)
        watch.temperatureDeviation = 0.2

        let nights = resolver.resolve([watch, oura])

        #expect(nights.count == 1)
        #expect(nights[0].recovery.ref == oura.ref)
        #expect(nights[0].recovery.hrv == 55)
        #expect(nights[0].recovery.hrvMetric == .rmssd)
        #expect(nights[0].recovery.lowestHeartRate == 48)
        #expect(nights[0].sources == [oura.ref, watch.ref])
    }

    @Test func healthKitIsUsedWhenOuraMissing() {
        let watch = Fixtures.night(.appleWatch, "2026-11-21", hrv: 40, metric: .sdnn)
        let oura = Fixtures.night(.ouraAPI, "2026-11-20")

        let nights = resolver.resolve([oura, watch])

        #expect(nights.map(\.recovery.source) == [.ouraAPI, .appleWatch])
    }

    @Test func picksLongestSleepWithinSameSource() {
        let nap = Fixtures.night(.appleWatch, "2026-11-20", sleepHours: 1)
        var main = Fixtures.night(.appleWatch, "2026-11-20", sleepHours: 7)
        main.ref = SourceRef(source: .appleWatch, recordID: "main")

        #expect(resolver.resolve([nap, main]).first?.recovery.ref.recordID == "main")
    }
}
