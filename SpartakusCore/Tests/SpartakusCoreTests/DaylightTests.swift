import Foundation
import Testing
@testable import SpartakusCore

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

    // MARK: Outdoor trainings

    let berlinPoint = Coordinate(latitude: 52.52, longitude: 13.405)

    func training(
        _ id: String, _ startISO: String, _ endISO: String, _ sport: ActivityType = .cycling,
        outdoor: Bool = true, location: Coordinate? = Coordinate(latitude: 52.52, longitude: 13.405)
    ) -> Training {
        let start = Fixtures.date(startISO)
        return Training(
            id: id, day: LocalDate(start, in: Fixtures.utc), start: start, end: Fixtures.date(endISO),
            sport: Sourced(sport, from: .garminViaHealthKit), category: sport.category,
            activeDuration: nil, distanceMeters: nil, energyKcal: nil, effort: 50, exertion: 10,
            averageHeartRate: nil, maxHeartRate: nil, isOutdoor: outdoor, location: location,
            sources: [SourceRef(source: .garminViaHealthKit, recordID: id)]
        )
    }

    func calculator(sunrise: String = "2026-11-25T07:00:00Z", sunset: String) -> DaylightCalculator {
        DaylightCalculator(timeZone: Fixtures.utc, sunlight: FixedSun(up: DateInterval(start: Fixtures.date(sunrise), end: Fixtures.date(sunset))))
    }

    @Test func anOutdoorTrainingAfterSunsetCountsUntilSunset() {
        let ride = training("ride", "2026-11-25T14:10:00Z", "2026-11-25T15:42:00Z")

        let result = calculator(sunset: "2026-11-25T14:40:00Z").day(day, samples: [], trainings: [ride])

        #expect(result.parts == [DaylightPart(origin: .training(ride.daylightTraining), minutes: 30)])
        #expect(result.minutes == 30)
    }

    @Test func watchAndTrainingDontCountTwice() {
        let run = training("run", "2026-11-25T12:00:00Z", "2026-11-25T13:00:00Z", .running)
        let samples = [sample("d1", "2026-11-25T12:05:00Z", minutes: 50), sample("d2", "2026-11-25T09:00:00Z", minutes: 10)]

        let result = calculator(sunset: "2026-11-25T16:00:00Z").day(day, samples: samples, trainings: [run])

        #expect(result.parts == [
            DaylightPart(origin: .watch, minutes: 10),
            DaylightPart(origin: .training(run.daylightTraining), minutes: 60),
        ])
        #expect(result.minutes == 70)
    }

    @Test func overlappingOutdoorTrainingsCountTheSharedMinutesOnce() {
        let walk = training("walk", "2026-11-25T12:00:00Z", "2026-11-25T13:00:00Z", .walking)
        let ride = training("ride", "2026-11-25T12:30:00Z", "2026-11-25T13:30:00Z")
        let samples = [sample("d1", "2026-11-25T12:30:00Z", minutes: 30), sample("d2", "2026-11-25T09:00:00Z", minutes: 10)]

        let result = calculator(sunset: "2026-11-25T16:00:00Z").day(day, samples: samples, trainings: [ride, walk])

        #expect(result.parts == [
            DaylightPart(origin: .watch, minutes: 10),
            DaylightPart(origin: .training(walk.daylightTraining), minutes: 60),
            DaylightPart(origin: .training(ride.daylightTraining), minutes: 30),
        ])
        #expect(result.minutes == 100)
    }

    @Test func theWatchWinsWhenItSawMoreDaylightThanTheTrainingsSunHours() {
        let ride = training("ride", "2026-11-25T14:00:00Z", "2026-11-25T16:00:00Z")
        let samples = [sample("d1", "2026-11-25T14:00:00Z", minutes: 50)]

        let result = calculator(sunset: "2026-11-25T14:30:00Z").day(day, samples: samples, trainings: [ride])

        #expect(result.parts == [DaylightPart(origin: .training(ride.daylightTraining), minutes: 50)])
    }

    @Test func watchSamplesReachingIntoATrainingCountOnlyTheirShareInside() {
        let run = training("run", "2026-11-25T12:00:00Z", "2026-11-25T13:00:00Z", .running)
        let samples = [sample("d1", "2026-11-25T11:50:00Z", minutes: 20)]

        let result = calculator(sunset: "2026-11-25T12:05:00Z").day(day, samples: samples, trainings: [run])

        #expect(result.parts == [
            DaylightPart(origin: .watch, minutes: 10),
            DaylightPart(origin: .training(run.daylightTraining), minutes: 10),
        ])
    }

    @Test func indoorTrainingsNeverCountAsDaylight() {
        let ride = training("ride", "2026-11-25T12:00:00Z", "2026-11-25T13:00:00Z", .cycling, outdoor: false)
        let samples = [sample("d1", "2026-11-25T12:10:00Z", minutes: 5)]

        let result = calculator(sunset: "2026-11-25T16:00:00Z").day(day, samples: samples, trainings: [ride])

        #expect(result.parts == [DaylightPart(origin: .watch, minutes: 5)])
    }

    @Test func aTrainingEntirelyInTheDarkAddsNoPart() {
        let run = training("run", "2026-11-25T18:00:00Z", "2026-11-25T19:00:00Z", .running)

        let result = calculator(sunset: "2026-11-25T16:00:00Z").day(day, samples: [], trainings: [run])

        #expect(result.parts.isEmpty)
    }

    @Test func trainingsOfOtherDaysDontCount() {
        let yesterday = training("ride", "2026-11-24T12:00:00Z", "2026-11-24T13:00:00Z")

        let result = calculator(sunrise: "2026-11-24T07:00:00Z", sunset: "2026-11-25T16:00:00Z").day(day, samples: [], trainings: [yesterday])

        #expect(result.parts.isEmpty)
    }

    @Test func aRideInBerlinCountsUntilTheRealSunset() {
        let winter = LocalDate(year: 2026, month: 12, day: 21)
        let ride = training("ride", "2026-12-21T14:00:00Z", "2026-12-21T16:00:00Z")

        let result = DaylightCalculator(timeZone: Fixtures.berlin).day(winter, samples: [], trainings: [ride])

        #expect(abs(result.minutes - 54) <= 2)
    }

    // MARK: Location of a training

    @Test func aTrainingWithoutLocationTakesTheNearestTrainingWithOne() {
        let munich = Coordinate(latitude: 48.14, longitude: 11.58)
        let walk = training("walk", "2026-11-25T12:00:00Z", "2026-11-25T13:00:00Z", .walking, location: nil)
        let near = training("near", "2026-11-23T12:00:00Z", "2026-11-23T13:00:00Z", location: munich)
        let far = training("far", "2026-11-10T12:00:00Z", "2026-11-10T13:00:00Z", location: berlinPoint)

        let locator = TrainingLocator(trainings: [far, walk, near], timeZone: Fixtures.berlin)

        #expect(locator.location(of: walk) == munich)
        #expect(locator.location(of: far) == berlinPoint)
    }

    @Test func withoutANearbyLocatedTrainingTheTimeZonesReferencePointIsUsed() {
        let walk = training("walk", "2026-11-25T12:00:00Z", "2026-11-25T13:00:00Z", .walking, location: nil)
        let monthsAgo = training("old", "2026-05-01T12:00:00Z", "2026-05-01T13:00:00Z", location: Coordinate(latitude: 40, longitude: -3))

        let locator = TrainingLocator(trainings: [walk, monthsAgo], timeZone: Fixtures.berlin)

        #expect(locator.location(of: walk) == TimeZoneReference.coordinate(of: Fixtures.berlin, at: walk.start))
    }

    @Test func timeZoneReferencePoints() {
        let date = Fixtures.date("2026-11-25T12:00:00Z")
        let berlin = TimeZoneReference.coordinate(of: Fixtures.berlin, at: date)
        let unlisted = TimeZoneReference.coordinate(of: TimeZone(identifier: "America/Bogota")!, at: date)
        let offsetOnly = TimeZoneReference.coordinate(of: TimeZone(secondsFromGMT: 3 * 3600)!, at: date)

        #expect(abs(berlin.latitude - 52.5) < 0.1 && abs(berlin.longitude - 13.4) < 0.1)
        #expect(unlisted.longitude == -75)
        #expect(offsetOnly.longitude == 45)
    }

    @Test func theDaysOfARangeCountTheirTrainings() {
        let ride = training("ride", "2026-11-24T12:00:00Z", "2026-11-24T13:00:00Z")
        let samples = [sample("d1", "2026-11-25T09:00:00Z", minutes: 12)]

        let days = calculator(sunrise: "2026-11-24T07:00:00Z", sunset: "2026-11-25T16:00:00Z")
            .days(from: day.adding(days: -1), through: day, samples: samples, trainings: [ride])

        #expect(days.map(\.minutes) == [60, 12])
    }
}

/// The sun is up during one fixed interval.
struct FixedSun: Sunlight {
    let up: DateInterval

    func sunUp(during interval: DateInterval, at coordinate: Coordinate) -> TimeInterval {
        interval.intersection(with: up)?.duration ?? 0
    }
}
