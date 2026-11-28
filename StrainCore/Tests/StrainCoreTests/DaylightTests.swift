import Foundation
import Testing
@testable import StrainCore

@Suite("Daylight")
struct DaylightTests {
    let day = LocalDate(year: 2026, month: 11, day: 25)

    func sample(_ id: String, _ startISO: String, minutes: Double, day: LocalDate? = nil) -> DaylightSample {
        let start = Fixtures.date(startISO)
        return DaylightSample(ref: SourceRef(source: .appleWatch, recordID: id), start: start, end: start.addingTimeInterval(minutes * 60),
                              minutes: minutes, day: day ?? LocalDate(start, in: Fixtures.utc))
    }

    @Test func receiverMirrorsDaylightFromTheSourceDevice() async throws {
        let morning = sample("d1", "2026-11-25T09:00:00Z", minutes: 12)
        let noon = sample("d2", "2026-11-25T12:30:00Z", minutes: 30)
        let local = MockPackageSource()
        local.range = day...day
        local.records[day] = DayRecords(daylight: [noon, morning])
        let remote = MockPackageStore()

        try await PackageUploader(local: local, remote: remote, timeZone: Fixtures.utc).upload(changedDays: [day])
        remote.changes = PackageChanges(packages: remote.uploads.current.flatMap { $0 }, token: Data("t".utf8))
        let result = try await CloudImporter(remote: remote).importChanges(since: nil)

        #expect(result.batch.daylight == [morning, noon])
        #expect(result.batch.replacing.contains { $0.kind == .daylight && $0.interval == day.interval(in: Fixtures.utc) })
    }

    @Test func packagesWithoutDaylightLeaveTheFieldOutAndOldOnesDecode() throws {
        let package = DayPackage(day: day, timeZone: Fixtures.utc, workouts: [], nights: [Fixtures.night(.ouraAPI, day.description)],
                                 activities: [], heartRates: [])
        let json = try JSONEncoder().encode(package)

        #expect(!String(decoding: json, as: UTF8.self).contains("daylight"))
        #expect(try JSONDecoder().decode(DayPackage.self, from: json).daylight.isEmpty)
    }

    @Test func packagesCarryOnlyTheDaylightOfTheirDay() throws {
        let today = sample("d1", "2026-11-25T09:00:00Z", minutes: 12)
        let tomorrow = sample("d2", "2026-11-26T09:00:00Z", minutes: 5)
        let package = DayPackage(day: day, timeZone: Fixtures.utc, workouts: [], nights: [], activities: [], heartRates: [],
                                 daylight: [tomorrow, today])

        #expect(try DayPackageCodec.decode(DayPackageCodec.encode(package)).daylight == [today])
        #expect(!package.isEmpty)
    }

    @Test func daylightDaysAreUploadedButNotRecomputed() {
        let batch = ImportBatch(daylight: [sample("d1", "2026-11-25T09:00:00Z", minutes: 12)])

        #expect(batch.vitalDays == [day])
        #expect(batch.affectedDays(in: Fixtures.utc).isEmpty)
        #expect(batch.recordCount == 1)
    }

    @Test func aDayAddsUpTheWatchMinutes() {
        let samples = [
            sample("d1", "2026-11-25T09:00:00Z", minutes: 12),
            sample("d2", "2026-11-25T12:30:00Z", minutes: 30.5),
            sample("d3", "2026-11-24T12:30:00Z", minutes: 7),
        ]

        let result = DaylightCalculator().day(day, samples: samples)

        #expect(result.day == day)
        #expect(result.minutes == 42.5)
        #expect(result.parts == [DaylightPart(origin: .watch, minutes: 42.5)])
    }

    @Test func aDayWithoutDaylightHasNoParts() {
        let result = DaylightCalculator().day(day, samples: [])

        #expect(result.minutes == 0)
        #expect(result.parts.isEmpty)
    }

    @Test func theLastSevenDaysEndOnTheDayAndIncludeEmptyDays() {
        let samples = [
            sample("d1", "2026-11-25T09:00:00Z", minutes: 12),
            sample("d2", "2026-11-21T09:00:00Z", minutes: 40),
            sample("d3", "2026-11-18T09:00:00Z", minutes: 99),
        ]

        let week = DaylightCalculator().days(endingOn: day, count: 7, samples: samples)

        #expect(week.map(\.day) == LocalDate.range(day.adding(days: -6), through: day))
        #expect(week.map(\.minutes) == [0, 0, 40, 0, 0, 0, 12])
        #expect(DaylightCalculator.average(week) == 52.0 / 7)
    }
}
