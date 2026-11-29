import Foundation
import Testing
@testable import SpartakusCore

@Suite("HealthKit mapping")
struct HealthKitMappingTests {
    let watch = HealthKitSourceInfo(bundleID: "com.apple.health.3F2A", productType: "Watch7,1")
    let phone = HealthKitSourceInfo(bundleID: "com.apple.health.9B1C", productType: "iPhone17,1")
    let oura = HealthKitSourceInfo(bundleID: "com.ouraring.oura", productType: "iPhone17,1")
    let garmin = HealthKitSourceInfo(bundleID: "com.garmin.connect.mobile", productType: "iPhone17,1")

    @Test func classifiesSources() {
        #expect(HealthKitSourceClassifier.classify(watch) == .appleWatch)
        #expect(HealthKitSourceClassifier.classify(oura) == .ouraViaHealthKit)
        #expect(HealthKitSourceClassifier.classify(garmin) == .garminViaHealthKit)
        #expect(HealthKitSourceClassifier.classify(phone) == .otherHealthKit)
        #expect(HealthKitSourceClassifier.classify(HealthKitSourceInfo(bundleID: "com.whoop.iphone", productType: "iPhone17,1")) == .whoopViaHealthKit)
        #expect(HealthKitSourceClassifier.classify(HealthKitSourceInfo(bundleID: "com.strava.stravaride", productType: "Watch6,2")) == .appleWatch)
    }

    func stage(_ id: String, _ start: String, _ end: String, _ stage: SleepStage, _ source: HealthKitSourceInfo) -> RawSleepSample {
        RawSleepSample(uuid: id, start: Fixtures.date(start), end: Fixtures.date(end), stage: stage, source: source)
    }

    @Test func buildsOneNightPerSourceFromFragmentedStages() {
        let samples = [
            stage("1", "2026-11-19T22:30:00Z", "2026-11-20T06:30:00Z", .inBed, watch),
            stage("2", "2026-11-19T22:45:00Z", "2026-11-20T01:00:00Z", .asleep, watch),
            stage("3", "2026-11-20T01:00:00Z", "2026-11-20T01:20:00Z", .awake, watch),
            stage("4", "2026-11-20T01:20:00Z", "2026-11-20T06:15:00Z", .asleep, watch),
            stage("5", "2026-11-20T01:30:00Z", "2026-11-20T02:00:00Z", .asleep, watch),
            stage("6", "2026-11-19T23:00:00Z", "2026-11-20T06:00:00Z", .asleep, oura),
            stage("7", "2026-11-20T13:00:00Z", "2026-11-20T13:30:00Z", .asleep, watch),
        ]
        let hrv = [RawQuantitySample(uuid: "h", start: Fixtures.date("2026-11-20T03:00:00Z"), value: 42, source: watch)]
        let hr = [
            RawQuantitySample(uuid: "a", start: Fixtures.date("2026-11-20T03:00:00Z"), value: 50, source: watch),
            RawQuantitySample(uuid: "b", start: Fixtures.date("2026-11-20T03:01:00Z"), value: 48, source: watch),
            RawQuantitySample(uuid: "c", start: Fixtures.date("2026-11-20T04:00:00Z"), value: 55, source: watch),
        ]

        let nights = SleepSessionBuilder(timeZone: Fixtures.utc).nights(sleep: samples, hrv: hrv, restingHeartRate: [], heartRate: hr)

        #expect(nights.filter { !$0.isNap }.count == 2)
        // The afternoon session is a nap of its own, not dropped and not the night.
        let nap = nights.first(where: \.isNap)!
        #expect(nap.source == .appleWatch)
        #expect(nap.sleepDuration == 1800)
        let watchNight = nights.first { $0.source == .appleWatch && !$0.isNap }!
        #expect(watchNight.night == LocalDate(year: 2026, month: 11, day: 20))
        #expect(watchNight.sleepDuration == 25_800)
        #expect(watchNight.hrv == 42)
        #expect(watchNight.hrvMetric == .sdnn)
        #expect(watchNight.lowestHeartRate == 49)
        #expect(watchNight.ref.recordID == "com.apple.health.3F2A|2026-11-20")
        #expect(nights.contains { $0.source == .ouraViaHealthKit })
    }

    @Test func fallsBackToRestingHeartRateSample() {
        let samples = [stage("1", "2026-11-19T23:00:00Z", "2026-11-20T06:00:00Z", .asleep, watch)]
        let resting = [RawQuantitySample(uuid: "r", start: Fixtures.date("2026-11-20T09:00:00Z"), value: 52, source: watch)]

        let night = SleepSessionBuilder(timeZone: Fixtures.utc).nights(sleep: samples, hrv: [], restingHeartRate: resting, heartRate: [])

        #expect(night.first?.lowestHeartRate == 52)
    }

    @Test func wakeDayFollowsTimeZone() {
        let samples = [stage("1", "2026-11-19T20:00:00Z", "2026-11-19T23:30:00Z", .asleep, watch)]

        #expect(SleepSessionBuilder(timeZone: Fixtures.utc).nights(sleep: samples, hrv: [], restingHeartRate: [], heartRate: []).first?.night.day == 19)
        #expect(SleepSessionBuilder(timeZone: Fixtures.berlin).nights(sleep: samples, hrv: [], restingHeartRate: [], heartRate: []).first?.night.day == 20)
    }
}
