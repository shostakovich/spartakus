import Foundation
import Testing
@testable import SpartakusCore

@Suite("Oura API client")
struct OuraAPIClientTests {
    @Test func followsNextTokenAndSendsAuthAndUserAgent() async throws {
        let http = MockHTTPClient { request in
            let url = request.url!.absoluteString
            if url.contains("next_token=abc") {
                return (200, #"{"data":[{"id":"w2","activity":"walking","start_datetime":"2026-11-20T12:00:00+01:00","end_datetime":"2026-11-20T12:30:00+01:00"}],"next_token":null}"#)
            }
            return (200, #"{"data":[{"id":"w1","activity":"cycling","start_datetime":"2026-11-20T08:00:00+01:00","end_datetime":"2026-11-20T09:00:00+01:00","calories":500}],"next_token":"abc"}"#)
        }
        let client = OuraAPIClient(http: http, tokens: MockTokenProvider(), userAgent: "Test/1")

        let workouts = try await client.workouts(from: LocalDate(year: 2026, month: 11, day: 1), to: LocalDate(year: 2026, month: 11, day: 21))

        #expect(workouts.map(\.id) == ["w1", "w2"])
        let requests = http.requests.current
        #expect(requests.count == 2)
        #expect(requests[0].url!.absoluteString.hasPrefix("https://api.ouraring.com/v2/usercollection/workout?"))
        #expect(requests[0].url!.query!.contains("start_date=2026-11-01"))
        #expect(requests[0].url!.query!.contains("end_date=2026-11-21"))
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer old")
        #expect(requests[0].value(forHTTPHeaderField: "User-Agent") == "Test/1")
    }

    @Test func retriesOnceWithFreshTokenAfter401() async throws {
        let http = MockHTTPClient { request in
            request.value(forHTTPHeaderField: "Authorization") == "Bearer old" ? (401, "{}") : (200, #"{"data":[],"next_token":null}"#)
        }
        let tokens = MockTokenProvider()

        _ = try await OuraAPIClient(http: http, tokens: tokens).sleep(from: LocalDate(year: 2026, month: 11, day: 1), to: LocalDate(year: 2026, month: 11, day: 2))

        #expect(tokens.refreshCount.current == 1)
        #expect(http.requests.current.count == 2)
    }

    @Test func surfacesRateLimit() async {
        let http = MockHTTPClient { _ in (429, "slow down") }

        await #expect(throws: HTTPStatusError(status: 429, body: "slow down")) {
            _ = try await OuraAPIClient(http: http, tokens: MockTokenProvider()).heartRate(from: .now, to: .now)
        }
    }

    @Test func heartRateUsesDatetimeParameters() async throws {
        let http = MockHTTPClient { _ in (200, #"{"data":[{"bpm":61,"source":"awake","timestamp":"2026-11-20T08:00:00+00:00"}],"next_token":null}"#) }

        let samples = try await OuraAPIClient(http: http, tokens: MockTokenProvider()).heartRate(from: Fixtures.date("2026-11-20T00:00:00Z"), to: Fixtures.date("2026-11-21T00:00:00Z"))

        #expect(samples.first?.bpm == 61)
        let query = try #require(http.requests.current.first?.url?.query)
        #expect(query.contains("start_datetime=2026-11-20T00:00:00Z"))
    }
}

@Suite("Oura mapping")
struct OuraMapperTests {
    func decode<T: Decodable>(_ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: Data(json.utf8))
    }

    @Test func mapsLongSleepWithHRVSeriesAndReadinessTemperature() throws {
        let sleeps: [OuraSleep] = try decode("""
        [{"id":"nap","day":"2026-11-20","bedtime_start":"2026-11-20T14:00:00+01:00","bedtime_end":"2026-11-20T14:40:00+01:00","type":"late_nap","total_sleep_duration":2000},
         {"id":"main","day":"2026-11-20","bedtime_start":"2026-11-19T23:10:00+01:00","bedtime_end":"2026-11-20T07:05:00+01:00","type":"long_sleep",
          "total_sleep_duration":25200,"time_in_bed":28500,"average_hrv":48,"average_heart_rate":55.5,"lowest_heart_rate":47,
          "hrv":{"interval":300,"items":[40,null,52],"timestamp":"2026-11-19T23:10:00+01:00"}},
         {"id":"gone","day":"2026-11-21","bedtime_start":"2026-11-20T23:10:00+01:00","bedtime_end":"2026-11-21T07:05:00+01:00","type":"deleted"}]
        """)
        let readiness: [OuraDailyReadiness] = try decode(#"[{"id":"r","day":"2026-11-20","score":80,"temperature_deviation":-0.21}]"#)

        let nights = OuraMapper.nights(sleeps: sleeps, readiness: readiness)

        #expect(nights.count == 2)
        #expect(nights.filter(\.isNap).map(\.ref.recordID) == ["nap"])
        let night = nights.first { !$0.isNap }!
        #expect(night.ref == SourceRef(source: .ouraAPI, recordID: "main"))
        #expect(night.night == LocalDate(year: 2026, month: 11, day: 20))
        #expect(night.sleepDuration == 25200)
        #expect(night.hrv == 48)
        #expect(night.hrvMetric == .rmssd)
        #expect(night.hrvSeries == [40, 52])
        #expect(night.lowestHeartRate == 47)
        #expect(night.temperatureDeviation == -0.21)
    }

    @Test func mapsWorkoutWithOffsetTimeZone() throws {
        let workouts: [OuraWorkout] = try decode(#"[{"id":"w","activity":"strength_training","start_datetime":"2026-11-20T18:00:00.000+01:00","end_datetime":"2026-11-20T18:45:00.000+01:00","calories":250.5,"source":"confirmed"}]"#)

        let mapped = OuraMapper.workouts(workouts)

        #expect(mapped.count == 1)
        #expect(mapped[0].category == .strength)
        #expect(mapped[0].start == Fixtures.date("2026-11-20T17:00:00Z"))
        #expect(mapped[0].timeZoneIdentifier.flatMap(TimeZone.init(identifier:))?.secondsFromGMT() == 3600)
        #expect(mapped[0].energyKcal == 250.5)
    }

    @Test func mapsHeartRateContextAndStableIDs() throws {
        let samples: [OuraHeartRate] = try decode(#"[{"bpm":120,"source":"workout","timestamp":"2026-11-20T08:00:00+00:00"},{"bpm":50,"source":"sleep","timestamp":"2026-11-20T03:00:00+00:00"},{"bpm":70,"source":"awake","timestamp":"2026-11-20T10:00:00+00:00"}]"#)

        let mapped = OuraMapper.heartRates(samples)

        #expect(mapped.map(\.context) == [.workout, .rest, .allDay])
        // Source, app and time are the identity, as in a stored series.
        #expect(mapped[0].ref == HeartRateSample.seriesRef(source: .ouraAPI, bundleID: OuraMapper.bundleID,
                                                           milliseconds: Int64(Fixtures.date("2026-11-20T08:00:00Z").timeIntervalSince1970) * 1000))
        #expect(OuraMapper.heartRates(samples) == mapped)
    }
}

@Suite("Oura importer")
struct OuraImporterTests {
    let now = Fixtures.date("2026-11-25T12:00:00Z")

    @Test func initialSyncFetchesHistoryAndReplacesWindow() async throws {
        let client = MockOuraFetching()
        client.workoutList = [OuraWorkout(id: "w", activity: "running", startDatetime: "2026-11-24T08:00:00+00:00", endDatetime: "2026-11-24T09:00:00+00:00")]
        let importer = OuraImporter(client: client, timeZone: Fixtures.utc, initialHistoryDays: 10, nightHistoryDays: 10, heartRateChunkDays: 7, now: { [now] in now })

        let result = try await importer.importChanges(since: nil)

        let calls = client.calls.current
        #expect(calls.contains("sleep 2026-11-15 2026-11-26"))
        #expect(calls.contains("workout 2026-11-15 2026-11-26"))
        #expect(calls.filter { $0.hasPrefix("heartrate") } == [
            "heartrate 2026-11-15T00:00:00Z 2026-11-22T00:00:00Z",
            "heartrate 2026-11-22T00:00:00Z 2026-11-25T12:00:00Z",
        ])
        #expect(result.batch.workouts.count == 1)
        #expect(result.batch.replacing.count == RecordKind.allCases.count)
        #expect(result.batch.replacing.allSatisfy { $0.sources == [.ouraAPI] && $0.interval.start == Fixtures.date("2026-11-15T00:00:00Z") })
        #expect(result.anchor.lastSync == now)
    }

    @Test func incrementalSyncOverlapsLastDays() async throws {
        let client = MockOuraFetching()
        let importer = OuraImporter(client: client, timeZone: Fixtures.utc, overlapDays: 3, now: { [now] in now })

        _ = try await importer.importChanges(since: SyncAnchor(lastSync: Fixtures.date("2026-11-24T06:00:00Z")))

        #expect(client.calls.current.contains("daily_activity 2026-11-21 2026-11-26".replacingOccurrences(of: "daily_activity", with: "activity")))
    }

    @Test func reimportingSameDataYieldsIdenticalBatch() async throws {
        let client = MockOuraFetching()
        client.heartRates = [OuraHeartRate(bpm: 60, source: "awake", timestamp: "2026-11-25T08:00:00+00:00")]
        let importer = OuraImporter(client: client, timeZone: Fixtures.utc, now: { [now] in now })
        let anchor = SyncAnchor(lastSync: Fixtures.date("2026-11-24T06:00:00Z"))

        let first = try await importer.importChanges(since: anchor)
        let second = try await importer.importChanges(since: anchor)

        #expect(first.batch == second.batch)
    }
}

@Suite("Oura OAuth")
struct OuraAuthenticatorTests {
    let now = Fixtures.date("2026-11-25T12:00:00Z")

    func authenticator(secret: String? = nil, store: MockTokenStore, web: MockWebAuthenticator, http: MockHTTPClient = MockHTTPClient { _ in (500, "") }) -> OuraAuthenticator {
        OuraAuthenticator(config: OuraOAuthConfig(clientID: "client", clientSecret: secret), web: web, store: store, http: http,
                          hasher: FakeHasher(), random: FixedRandom(), now: { [now] in now })
    }

    static func state(in url: URL) -> String {
        URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "state" }!.value!
    }

    @Test func clientSideFlowStoresTokenFromFragment() async throws {
        let store = MockTokenStore()
        let web = MockWebAuthenticator { url in
            URL(string: "spartakus://oauth/oura#access_token=abc&token_type=bearer&expires_in=2592000&state=\(Self.state(in: url))")!
        }
        let auth = authenticator(store: store, web: web)

        try await auth.connect()

        let query = try #require(web.requestedURL.current?.query)
        #expect(query.contains("response_type=token"))
        #expect(query.contains("redirect_uri=spartakus://oauth/oura"))
        #expect(!query.contains("code_challenge"))
        #expect(store.token.current == OuraToken(accessToken: "abc", refreshToken: nil, expiresAt: now.addingTimeInterval(2_592_000)))
        #expect(try await auth.accessToken() == "abc")
    }

    @Test func rejectsStateMismatch() async {
        let web = MockWebAuthenticator { _ in URL(string: "spartakus://oauth/oura#access_token=abc&state=evil")! }

        await #expect(throws: OuraAuthError.stateMismatch) {
            try await authenticator(store: MockTokenStore(), web: web).connect()
        }
    }

    @Test func surfacesDeniedAuthorization() async {
        let web = MockWebAuthenticator { _ in URL(string: "spartakus://oauth/oura?error=access_denied")! }

        await #expect(throws: OuraAuthError.authorizationDenied("access_denied")) {
            try await authenticator(store: MockTokenStore(), web: web).connect()
        }
    }

    @Test func codeFlowUsesPKCEAndExchangesCode() async throws {
        let store = MockTokenStore()
        let web = MockWebAuthenticator { url in URL(string: "spartakus://oauth/oura?code=xyz&state=\(Self.state(in: url))")! }
        let http = MockHTTPClient { _ in (200, #"{"access_token":"a1","refresh_token":"r1","expires_in":86400,"token_type":"bearer"}"#) }

        try await authenticator(secret: "s3cret", store: store, web: web, http: http).connect()

        let query = try #require(web.requestedURL.current?.query)
        #expect(query.contains("response_type=code"))
        #expect(query.contains("code_challenge_method=S256"))
        let request = try #require(http.requests.current.first)
        #expect(request.url == OuraOAuthConfig.tokenURL)
        let body = String(decoding: request.httpBody!, as: UTF8.self)
        #expect(body.contains("grant_type=authorization_code"))
        #expect(body.contains("code=xyz"))
        #expect(body.contains("code_verifier="))
        #expect(body.contains("client_secret=s3cret"))
        #expect(store.token.current?.refreshToken == "r1")
    }

    @Test func refreshesExpiredTokenOnceAndStoresRotatedRefreshToken() async throws {
        let store = MockTokenStore(OuraToken(accessToken: "old", refreshToken: "r1", expiresAt: now.addingTimeInterval(-10)))
        let http = MockHTTPClient { _ in (200, #"{"access_token":"a2","refresh_token":"r2","expires_in":86400}"#) }
        let auth = authenticator(secret: "s", store: store, web: MockWebAuthenticator { $0 }, http: http)

        async let first = auth.accessToken()
        async let second = auth.accessToken()
        let tokens = try await [first, second]

        #expect(tokens == ["a2", "a2"])
        #expect(http.requests.current.count == 1)
        #expect(store.token.current?.refreshToken == "r2")
        #expect(String(decoding: http.requests.current[0].httpBody!, as: UTF8.self).contains("refresh_token=r1"))
    }

    @Test func expiredClientSideTokenRequiresReconnect() async {
        let store = MockTokenStore(OuraToken(accessToken: "old", refreshToken: nil, expiresAt: now.addingTimeInterval(-10)))

        await #expect(throws: OuraAuthError.reconnectRequired) {
            _ = try await authenticator(store: store, web: MockWebAuthenticator { $0 }).accessToken()
        }
    }

    @Test func rejectedRefreshClearsToken() async {
        let store = MockTokenStore(OuraToken(accessToken: "old", refreshToken: "used", expiresAt: now.addingTimeInterval(-10)))
        let http = MockHTTPClient { _ in (400, #"{"error":"invalid_grant"}"#) }

        await #expect(throws: OuraAuthError.self) {
            _ = try await authenticator(secret: "s", store: store, web: MockWebAuthenticator { $0 }, http: http).accessToken()
        }
        #expect(store.token.current == nil)
    }
}

@Suite("Night backfill")
struct NightBackfillTests {
    let now = Fixtures.date("2026-11-25T12:00:00Z")
    let today = LocalDate(year: 2026, month: 11, day: 25)

    @Test func chunksGoBackwardsUntilTheTarget() {
        var tokens: [String: Data] = [:]
        var chunks: [ClosedRange<LocalDate>] = []
        while let chunk = HistoryBackfill.nights.nextChunk(tokens: tokens, today: today, historyDays: 1000, regularHistoryDays: 120, chunkDays: 365) {
            chunks.append(chunk)
            HistoryBackfill.nights.markCovered(&tokens, from: chunk.lowerBound)
        }
        #expect(chunks.first?.upperBound == today.adding(days: -121))
        #expect(chunks.last?.lowerBound == today.adding(days: -1000))
        #expect(chunks.count == 3)
        for (newer, older) in zip(chunks, chunks.dropFirst()) {
            #expect(older.upperBound.adding(days: 1) == newer.lowerBound)
        }
        // Done stays done the next days; a longer history continues further back.
        #expect(HistoryBackfill.nights.nextChunk(tokens: tokens, today: today.adding(days: 30), historyDays: 1000, regularHistoryDays: 120, chunkDays: 365) == nil)
        #expect(HistoryBackfill.nights.nextChunk(tokens: tokens, today: today, historyDays: 1200, regularHistoryDays: 120, chunkDays: 365)?.upperBound
                == today.adding(days: -1001))
        #expect(HistoryBackfill.nights.nextChunk(tokens: [:], today: today, historyDays: 120, regularHistoryDays: 120, chunkDays: 365) == nil)
    }

    func sleep(_ id: String, _ day: String) -> OuraSleep {
        let date = LocalDate(isoString: day)!
        return OuraSleep(id: id, day: day, bedtimeStart: "\(date.adding(days: -1))T23:00:00+00:00", bedtimeEnd: "\(day)T07:00:00+00:00",
                         type: "long_sleep", totalSleepDuration: 27_000, lowestHeartRate: 52)
    }

    @Test func regularSyncLeavesOldNightsToTheBackfill() async throws {
        let client = MockOuraFetching()
        client.sleeps = [sleep("old", "2024-03-10"), sleep("new", "2026-11-24")]
        let importer = OuraImporter(client: client, timeZone: Fixtures.utc, initialHistoryDays: 10, nightHistoryDays: 1000, now: { [now] in now })

        let regular = try await importer.importChanges(since: SyncAnchor(tokens: ["keep": Data([1])], lastSync: Fixtures.date("2026-11-24T06:00:00Z")))
        #expect(regular.batch.nights.map(\.ref.recordID) == ["new"])
        #expect(regular.anchor.tokens["keep"] == Data([1]))
        #expect(try await importer.backfillChunk(.nights, since: nil) == nil)

        var anchor = regular.anchor
        var nights: [String] = []
        var steps = 0
        while let chunk = try await importer.backfillChunk(.nights, since: anchor) {
            nights += chunk.batch.nights.map(\.ref.recordID)
            #expect(chunk.batch.replacing.allSatisfy { $0.kind == .night && $0.sources == [.ouraAPI] })
            #expect(chunk.anchor.lastSync == anchor.lastSync)
            anchor = chunk.anchor
            steps += 1
        }
        #expect(nights == ["old"])
        #expect(steps == 3)
        #expect(client.calls.current.filter { $0.hasPrefix("heartrate") }.count == 1)
    }
}

final class MockBackfillImporter: HistoryBackfilling, @unchecked Sendable {
    let id: String
    let chunks: Locked<[ImportResult]>
    let error: (any Error)?

    init(id: String, chunks: [ImportResult], error: (any Error)? = nil) {
        self.id = id
        self.chunks = Locked(chunks)
        self.error = error
    }

    func importChanges(since anchor: SyncAnchor?) async throws -> ImportResult {
        ImportResult(batch: ImportBatch(), anchor: SyncAnchor(lastSync: .now))
    }

    func backfillChunk(_ backfill: HistoryBackfill, since anchor: SyncAnchor?) async throws -> ImportResult? {
        guard backfill == .nights else { return nil }
        if let error { throw error }
        return chunks.withValue { $0.isEmpty ? nil : $0.removeFirst() }
    }
}

@Suite("Backfill steps")
struct BackfillStepTests {
    @Test func oneChunkPerStepAcrossImportersThenDone() async {
        let store = MockStore()
        let night = Fixtures.night(.ouraAPI, "2024-01-01")
        func chunk(_ from: String) -> ImportResult {
            var tokens: [String: Data] = [:]
            HistoryBackfill.nights.markCovered(&tokens, from: LocalDate(isoString: from)!)
            return ImportResult(batch: ImportBatch(nights: [night]), anchor: SyncAnchor(tokens: tokens))
        }
        let failing = MockBackfillImporter(id: "broken", chunks: [], error: SomeError())
        let a = MockBackfillImporter(id: "a", chunks: [chunk("2025-01-01"), chunk("2024-01-01")])
        let b = MockBackfillImporter(id: "b", chunks: [chunk("2023-06-01")])
        let coordinator = SyncCoordinator(importers: [failing, a, b], store: store, timeZone: Fixtures.utc)

        var reached: [LocalDate?] = []
        while true {
            let step = await coordinator.backfillStep()
            #expect(step.failures.keys.contains("broken"))
            guard step.progressed else { break }
            #expect(step.affectedDays.contains(LocalDate(year: 2024, month: 1, day: 1)))
            reached.append(step.reachedBack)
        }
        #expect(reached == ["2025-01-01", "2024-01-01", "2023-06-01"].map(LocalDate.init(isoString:)))
        #expect(store.applied.current.map(\.0) == ["a", "a", "b"])
    }
}
