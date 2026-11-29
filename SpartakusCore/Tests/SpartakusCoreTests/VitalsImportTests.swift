import Foundation
import Testing
@testable import SpartakusCore

@Suite("Night vitals import")
struct VitalsImportTests {
    let now = Fixtures.date("2026-11-25T12:00:00Z")

    @Test func nightsWithoutVitalsEncodeAsBeforeAndOldPayloadsDecode() throws {
        let night = Fixtures.night(.ouraAPI, "2026-11-20")
        let json = String(decoding: try JSONEncoder().encode(night), as: UTF8.self)
        #expect(!json.contains("respiratoryRate"))
        #expect(!json.contains("oxygenSaturation"))

        // A payload written by a version without the fields.
        let decoded = try JSONDecoder().decode(NightlyRecovery.self, from: Data(json.utf8))
        #expect(decoded == night)
        #expect(decoded.respiratoryRate == nil)

        let withVitals = Fixtures.night(.ouraAPI, "2026-11-20", respiratoryRate: 14.5, spo2: 96)
        #expect(try JSONDecoder().decode(NightlyRecovery.self, from: JSONEncoder().encode(withVitals)) == withVitals)
    }

    @Test func resolverFillsVitalsFromLowerPrioritySources() {
        let oura = Fixtures.night(.ouraAPI, "2026-11-20", respiratoryRate: 14.5)
        let watch = Fixtures.night(.appleWatch, "2026-11-20", respiratoryRate: 15.5, spo2: 96)

        let resolved = NightlyRecoveryResolver().resolve([oura, watch]).first!

        #expect(resolved.recovery.respiratoryRate == 14.5)
        #expect(resolved.recovery.oxygenSaturation == 96)
        #expect(resolved.sources.count == 2)
    }

    @Test func ouraSleepDecodesBreathAndSpO2MapsByDay() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let sleep = try decoder.decode(OuraSleep.self, from: Data(#"""
        {"id":"s","day":"2026-11-20","bedtime_start":"2026-11-19T23:00:00+00:00","bedtime_end":"2026-11-20T07:00:00+00:00",
         "type":"long_sleep","total_sleep_duration":27000,"average_breath":14.75,"lowest_heart_rate":43}
        """#.utf8))
        let spo2 = try decoder.decode(OuraDailySpO2.self, from: Data(#"{"id":"o","day":"2026-11-20","spo2_percentage":{"average":96.4}}"#.utf8))
        let empty = OuraDailySpO2(id: "x", day: "2026-11-21", spo2Percentage: nil)

        let nights = OuraMapper.nights(sleeps: [sleep], readiness: [], spo2: [spo2, empty])

        #expect(sleep.averageBreath == 14.75)
        #expect(nights.first?.respiratoryRate == 14.75)
        #expect(nights.first?.oxygenSaturation == 96.4)
    }

    @Test func spo2WithoutScopeDoesNotRefreshTheToken() async throws {
        let http = MockHTTPClient { _ in (401, "{}") }
        let tokens = MockTokenProvider()

        await #expect(throws: HTTPStatusError.self) {
            _ = try await OuraAPIClient(http: http, tokens: tokens).dailySpO2(from: LocalDate(year: 2026, month: 11, day: 1),
                                                                               to: LocalDate(year: 2026, month: 11, day: 2))
        }
        #expect(tokens.refreshCount.current == 0)
        #expect(http.requests.current.first?.url?.path.hasSuffix("daily_spo2") == true)
    }

    @Test func failingSpO2DoesNotFailTheImport() async throws {
        let client = MockOuraFetching()
        client.sleeps = [OuraSleep(id: "s", day: "2026-11-24", bedtimeStart: "2026-11-23T23:00:00+00:00", bedtimeEnd: "2026-11-24T07:00:00+00:00",
                                   type: "long_sleep", totalSleepDuration: 27_000, lowestHeartRate: 43, averageBreath: 15)]
        client.spo2Error = HTTPStatusError(status: 401, body: "")
        let importer = OuraImporter(client: client, timeZone: Fixtures.utc, now: { [now] in now })

        let result = try await importer.importChanges(since: SyncAnchor(lastSync: Fixtures.date("2026-11-24T06:00:00Z")))

        #expect(result.batch.nights.first?.respiratoryRate == 15)
        #expect(result.batch.nights.first?.oxygenSaturation == nil)
        #expect(client.calls.current.contains { $0.hasPrefix("spo2") })
    }

    @Test func backfillRunsOnceMoreFromYesterdayAfterTheUpgrade() {
        let today = LocalDate(year: 2026, month: 11, day: 25)
        let legacy = ["nightsBackfilledFrom": Data("2016-11-27".utf8)]

        let first = HistoryBackfill.nights.nextChunk(tokens: legacy, today: today, historyDays: 3650, regularHistoryDays: 120, chunkDays: 365)
        #expect(first?.upperBound == today.adding(days: -1))

        var tokens = legacy
        HistoryBackfill.nights.markCovered(&tokens, from: first!.lowerBound)
        #expect(HistoryBackfill.nights.nextChunk(tokens: tokens, today: today, historyDays: 3650, regularHistoryDays: 120, chunkDays: 365)?.upperBound
                == first!.lowerBound.adding(days: -1))
        let fromV2 = ["nightsBackfilledFrom.v2": Data("2016-11-27".utf8)]
        #expect(HistoryBackfill.nights.nextChunk(tokens: fromV2, today: today, historyDays: 3650, regularHistoryDays: 120, chunkDays: 365)?.upperBound
                == today.adding(days: -1))
        // Fresh installs still start behind the regular window.
        #expect(HistoryBackfill.nights.nextChunk(tokens: [:], today: today, historyDays: 3650, regularHistoryDays: 120, chunkDays: 365)?.upperBound
                == today.adding(days: -121))
    }

    @Test func healthKitNightsAverageVitalsInsideTheSleepWindow() {
        let watch = HealthKitSourceInfo(bundleID: "com.apple.health.3F2A", productType: "Watch7,1")
        let phone = HealthKitSourceInfo(bundleID: "com.apple.health.9B1C", productType: "iPhone17,1")
        let sleep = [RawSleepSample(uuid: "1", start: Fixtures.date("2026-11-19T23:00:00Z"), end: Fixtures.date("2026-11-20T06:00:00Z"),
                                    stage: .asleep, source: watch)]
        func sample(_ id: String, _ iso: String, _ value: Double, _ source: HealthKitSourceInfo) -> RawQuantitySample {
            RawQuantitySample(uuid: id, start: Fixtures.date(iso), value: value, source: source)
        }
        let breath = [sample("a", "2026-11-20T01:00:00Z", 14, watch), sample("b", "2026-11-20T03:00:00Z", 16, watch),
                      sample("c", "2026-11-20T03:00:00Z", 30, phone), sample("d", "2026-11-20T12:00:00Z", 22, watch)]
        let oxygen = [sample("e", "2026-11-20T02:00:00Z", 0.95, watch), sample("f", "2026-11-20T04:00:00Z", 0.97, watch)]

        let night = SleepSessionBuilder(timeZone: Fixtures.utc)
            .nights(sleep: sleep, hrv: [], restingHeartRate: [], heartRate: [], respiratoryRate: breath, oxygenSaturation: oxygen).first

        #expect(night?.respiratoryRate == 15)
        #expect(abs((night?.oxygenSaturation ?? 0) - 96) < 1e-9)
    }
}
