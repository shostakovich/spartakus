import Foundation
import Testing
@testable import SpartakusCore

@Suite("Naps")
struct NapTests {
    let berlin = Fixtures.berlin

    func date(_ iso: String) -> Date { Fixtures.date(iso) }

    func record(_ source: DataSource, _ id: String, night: String, _ start: String, _ end: String, minutes: Double,
                kind: SleepKind? = nil, hrv: Double? = 70) -> NightlyRecovery {
        NightlyRecovery(ref: SourceRef(source: source, recordID: id), night: LocalDate(isoString: night)!,
                        sleepStart: date(start), sleepEnd: date(end), sleepDuration: minutes * 60,
                        hrv: kind == .nap ? nil : hrv, lowestHeartRate: kind == .nap ? nil : 42, kind: kind)
    }

    // MARK: Import

    @Test func ouraKeepsNapsApartFromTheNight() {
        func sleep(_ id: String, _ day: String, _ start: String, _ end: String, _ type: String, minutes: Double) -> OuraSleep {
            OuraSleep(id: id, day: day, bedtimeStart: start, bedtimeEnd: end, type: type, totalSleepDuration: minutes * 60, lowestHeartRate: 43)
        }
        let sleeps = [
            sleep("main", "2026-11-20", "2026-11-19T21:00:00+01:00", "2026-11-20T05:15:00+01:00", "long_sleep", minutes: 450),
            sleep("nap", "2026-11-20", "2026-11-20T14:00:00+01:00", "2026-11-20T14:30:00+01:00", "sleep", minutes: 25),
            sleep("rest", "2026-11-20", "2026-11-20T16:00:00+01:00", "2026-11-20T16:20:00+01:00", "rest", minutes: 15),
            // The Sunday that started this: the API had only the afternoon nap for the day.
            sleep("lonely", "2026-11-22", "2026-11-22T14:55:00+01:00", "2026-11-22T15:18:00+01:00", "sleep", minutes: 10),
            // No long_sleep, but four hours: that is the night.
            sleep("short", "2026-11-23", "2026-11-23T01:00:00+01:00", "2026-11-23T05:00:00+01:00", "sleep", minutes: 230),
        ]

        let mapped = OuraMapper.nights(sleeps: sleeps, readiness: [])

        #expect(mapped.filter { !$0.isNap }.map(\.ref.recordID) == ["main", "short"])
        #expect(mapped.filter(\.isNap).map(\.ref.recordID) == ["nap", "lonely"])
        #expect(mapped.first { $0.ref.recordID == "nap" }?.lowestHeartRate == nil)
    }

    @Test func aShortDaytimeSessionIsNeverTheNight() {
        let watch = HealthKitSourceInfo(bundleID: "com.apple.health.3F2A", productType: "Watch7,1")
        let samples = [RawSleepSample(uuid: "1", start: date("2026-11-22T13:55:00Z"), end: date("2026-11-22T14:20:00Z"), stage: .asleep, source: watch),
                       RawSleepSample(uuid: "2", start: date("2026-11-23T01:00:00Z"), end: date("2026-11-23T03:00:00Z"), stage: .asleep, source: watch)]

        let nights = SleepSessionBuilder(timeZone: Fixtures.utc).nights(sleep: samples, hrv: [], restingHeartRate: [], heartRate: [])

        // A daytime 25 minutes: nap. Two hours before dawn: a short night, but still the night.
        #expect(nights.map(\.isNap) == [true, false])
        #expect(nights[0].ref.recordID.contains("|nap|"))
    }

    // MARK: Resolution

    @Test func aNapMistakenForTheNightDoesNotWinByPriority() throws {
        // Stored before naps were marked: the Oura API "night" is the 10-minute afternoon nap.
        let records = [
            record(.ouraAPI, "nap", night: "2026-11-22", "2026-11-22T12:55:00Z", "2026-11-22T13:18:00Z", minutes: 10, hrv: nil),
            record(.appleWatch, "w", night: "2026-11-22", "2026-11-21T20:09:00Z", "2026-11-22T04:30:00Z", minutes: 490),
            record(.ouraViaHealthKit, "o", night: "2026-11-22", "2026-11-21T20:08:00Z", "2026-11-22T04:28:00Z", minutes: 454),
        ]

        let night = try #require(NightlyRecoveryResolver().resolve(records).first)

        #expect(night.recovery.source == .ouraViaHealthKit)
        #expect(night.recovery.sleepDuration == 454 * 60)
        #expect(!night.sources.contains { $0.recordID == "nap" })
    }

    @Test func napsAreNotNightsAndCountTowardTheNextNight() {
        let resolver = NightlyRecoveryResolver()
        let records = [
            record(.ouraAPI, "n22", night: "2026-11-22", "2026-11-21T20:00:00Z", "2026-11-22T04:30:00Z", minutes: 480),
            // Afternoon nap on the 22nd: toward the night ending on the 23rd.
            record(.ouraAPI, "a", night: "2026-11-22", "2026-11-22T13:00:00Z", "2026-11-22T13:30:00Z", minutes: 25, kind: .nap),
            // The watch saw the same nap: only the higher-priority source counts.
            record(.appleWatch, "b", night: "2026-11-22", "2026-11-22T13:02:00Z", "2026-11-22T13:31:00Z", minutes: 28, kind: .nap),
            // A piece of the night that a source split off: inside the main sleep, so not a nap.
            record(.appleWatch, "c", night: "2026-11-22", "2026-11-21T20:00:00Z", "2026-11-21T22:00:00Z", minutes: 110, kind: .nap),
            // Dozing off before dawn on the 24th: toward the night ending that morning.
            record(.appleWatch, "d", night: "2026-11-24", "2026-11-23T23:10:00Z", "2026-11-23T23:40:00Z", minutes: 20, kind: .nap),
        ]

        let nights = resolver.resolve(records)
        let naps = resolver.naps(records, nights: nights, timeZone: berlin)

        #expect(nights.map(\.night) == [LocalDate(year: 2026, month: 11, day: 22)])
        #expect(naps == [LocalDate(year: 2026, month: 11, day: 23): 25.0 / 60, LocalDate(year: 2026, month: 11, day: 24): 20.0 / 60])
    }

    // MARK: Need, debt, bedtime

    @Test func napsLowerDebtAndTonightsNeed() throws {
        let day = LocalDate(year: 2026, month: 11, day: 26)
        // 7 h a night against 8 h: debt grows by an hour a night.
        let nights = (-13...0).map { offset -> NightlyRecovery in
            let night = day.adding(days: offset)
            let end = night.startDate(in: berlin).addingTimeInterval(6 * 3600)
            return NightlyRecovery(ref: SourceRef(source: .ouraAPI, recordID: "n\(offset)"), night: night,
                                   sleepStart: end.addingTimeInterval(-7 * 3600), sleepEnd: end, sleepDuration: 7 * 3600, hrv: 60, lowestHeartRate: 45)
        }
        let napStart = day.startDate(in: berlin).addingTimeInterval(14 * 3600)
        let nap = NightlyRecovery(ref: SourceRef(source: .ouraAPI, recordID: "nap"), night: day, sleepStart: napStart,
                                  sleepEnd: napStart.addingTimeInterval(1800), sleepDuration: 1800, kind: .nap)
        let yesterdayNap = NightlyRecovery(ref: SourceRef(source: .ouraAPI, recordID: "nap-1"), night: day.adding(days: -1),
                                           sleepStart: napStart.addingTimeInterval(-86_400), sleepEnd: napStart.addingTimeInterval(-86_400 + 3600),
                                           sleepDuration: 3600, kind: .nap)
        let engine = MetricsEngine(settings: MetricsSettings(), timeZone: berlin)

        let without = try #require(engine.dashboard(day: day, workouts: [], heartRates: [], overrides: [], nights: nights, loads: []).sleep)
        let with = try #require(engine.dashboard(day: day, workouts: [], heartRates: [], overrides: [], nights: nights + [nap, yesterdayNap],
                                                 loads: []).sleep)

        // Yesterday's nap counts toward last night: slept 8 h, an hour less debt.
        #expect(with.napHours == 1)
        #expect(with.totalSleptHours == 8)
        #expect(abs(with.debtHours - (without.debtHours - 1)) < 1e-9)
        // Today's nap shortens what tonight still has to bring.
        #expect(with.tonight.napHours == 0.5)
        #expect(abs(with.tonight.remainingHours - (with.tonight.totalHours - 0.5)) < 1e-9)
        #expect(without.tonight.napHours == 0)
        let idealWith = try #require(with.bedtime?.idealBedtime), idealWithout = try #require(without.bedtime?.idealBedtime)
        #expect(idealWith > idealWithout)
    }
}
