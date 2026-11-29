import Foundation
import Testing
@testable import SpartakusCore

@Suite("Sun times")
struct SolarTests {
    let berlin = Coordinate(latitude: 52.52, longitude: 13.405)
    let tromso = Coordinate(latitude: 69.65, longitude: 18.96)

    func expect(_ sun: SunDay, rises sunrise: String, sets sunset: String, within minutes: Double = 2) {
        guard case let .risesAndSets(rise, set) = sun else {
            Issue.record("expected sunrise and sunset, got \(sun)")
            return
        }
        #expect(abs(rise.timeIntervalSince(Fixtures.date(sunrise))) <= minutes * 60, "sunrise \(rise)")
        #expect(abs(set.timeIntervalSince(Fixtures.date(sunset))) <= minutes * 60, "sunset \(set)")
    }

    @Test func berlinAtTheSummerSolstice() {
        let sun = SolarCalculator().sun(on: LocalDate(year: 2026, month: 6, day: 21), at: berlin, timeZone: Fixtures.berlin)

        expect(sun, rises: "2026-06-21T04:43:00+02:00", sets: "2026-06-21T21:33:00+02:00")
    }

    @Test func berlinAtTheWinterSolstice() {
        let sun = SolarCalculator().sun(on: LocalDate(year: 2026, month: 12, day: 21), at: berlin, timeZone: Fixtures.berlin)

        expect(sun, rises: "2026-12-21T08:15:00+01:00", sets: "2026-12-21T15:54:00+01:00")
    }

    @Test func polarNightAndPolarDay() {
        let oslo = TimeZone(identifier: "Europe/Oslo")!

        #expect(SolarCalculator().sun(on: LocalDate(year: 2026, month: 12, day: 21), at: tromso, timeZone: oslo) == .polarNight)
        #expect(SolarCalculator().sun(on: LocalDate(year: 2026, month: 6, day: 21), at: tromso, timeZone: oslo) == .polarDay)
    }

    @Test func sunUpDuringAnIntervalEndsAtSunset() {
        let ride = DateInterval(start: Fixtures.date("2026-12-21T15:00:00+01:00"), end: Fixtures.date("2026-12-21T17:00:00+01:00"))

        let seconds = SolarCalculator().sunUp(during: ride, at: berlin)

        #expect(abs(seconds - 54 * 60) <= 120)
    }

    @Test func sunUpCoversTheWholeIntervalInPolarDayAndNoneInPolarNight() {
        let summer = DateInterval(start: Fixtures.date("2026-06-21T22:00:00Z"), duration: 4 * 3600)
        let winter = DateInterval(start: Fixtures.date("2026-12-21T10:00:00Z"), duration: 2 * 3600)

        #expect(abs(SolarCalculator().sunUp(during: summer, at: tromso) - 4 * 3600) < 1)
        #expect(SolarCalculator().sunUp(during: winter, at: tromso) == 0)
    }

    @Test func sunUpSpansSeveralDays() {
        let week = DateInterval(start: Fixtures.date("2026-12-18T00:00:00+01:00"), end: Fixtures.date("2026-12-25T00:00:00+01:00"))

        let hours = SolarCalculator().sunUp(during: week, at: berlin) / 3600

        #expect(abs(hours - 7 * 7.65) < 0.2)
    }
}
