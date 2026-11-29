import Foundation
@testable import SpartakusCore

final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()

    init(_ value: Value) { self.value = value }

    func withValue<T>(_ body: (inout Value) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }

    var current: Value { withValue { $0 } }
}

final class MockHTTPClient: HTTPClient, @unchecked Sendable {
    let requests = Locked<[URLRequest]>([])
    private let responder: @Sendable (URLRequest) -> (Int, String)

    init(_ responder: @escaping @Sendable (URLRequest) -> (Int, String)) {
        self.responder = responder
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.withValue { $0.append(request) }
        let (status, body) = responder(request)
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

final class MockTokenProvider: OuraTokenProviding, @unchecked Sendable {
    let refreshCount = Locked(0)

    func accessToken() async throws -> String { refreshCount.current == 0 ? "old" : "new" }

    func tokenAfterUnauthorized() async throws -> String {
        refreshCount.withValue { $0 += 1 }
        return "new"
    }
}

final class MockOuraFetching: OuraFetching, @unchecked Sendable {
    let calls = Locked<[String]>([])
    var sleeps: [OuraSleep] = []
    var readiness: [OuraDailyReadiness] = []
    var workoutList: [OuraWorkout] = []
    var activities: [OuraDailyActivity] = []
    var heartRates: [OuraHeartRate] = []
    var spo2: [OuraDailySpO2] = []
    var spo2Error: (any Error)?

    func sleep(from: LocalDate, to: LocalDate) async throws -> [OuraSleep] {
        calls.withValue { $0.append("sleep \(from) \(to)") }
        return sleeps.filter { LocalDate(isoString: $0.day).map { (from...to).contains($0) } ?? true }
    }

    func dailyReadiness(from: LocalDate, to: LocalDate) async throws -> [OuraDailyReadiness] {
        calls.withValue { $0.append("readiness \(from) \(to)") }
        return readiness
    }

    func dailySpO2(from: LocalDate, to: LocalDate) async throws -> [OuraDailySpO2] {
        calls.withValue { $0.append("spo2 \(from) \(to)") }
        if let spo2Error { throw spo2Error }
        return spo2
    }

    func workouts(from: LocalDate, to: LocalDate) async throws -> [OuraWorkout] {
        calls.withValue { $0.append("workout \(from) \(to)") }
        return workoutList
    }

    func dailyActivity(from: LocalDate, to: LocalDate) async throws -> [OuraDailyActivity] {
        calls.withValue { $0.append("activity \(from) \(to)") }
        return activities
    }

    func heartRate(from: Date, to: Date) async throws -> [OuraHeartRate] {
        calls.withValue { $0.append("heartrate \(ISODate.string(from)) \(ISODate.string(to))") }
        return heartRates.filter { sample in ISODate.parse(sample.timestamp).map { $0 >= from && $0 < to } ?? true }
    }
}

final class MockTokenStore: OuraTokenStoring, @unchecked Sendable {
    let token: Locked<OuraToken?>
    init(_ token: OuraToken? = nil) { self.token = Locked(token) }
    func loadToken() throws -> OuraToken? { token.current }
    func saveToken(_ token: OuraToken) throws { self.token.withValue { $0 = token } }
    func deleteToken() throws { token.withValue { $0 = nil } }
}

final class MockWebAuthenticator: WebAuthenticating, @unchecked Sendable {
    let requestedURL = Locked<URL?>(nil)
    private let callback: @Sendable (URL) -> URL

    init(_ callback: @escaping @Sendable (URL) -> URL) { self.callback = callback }

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        requestedURL.withValue { $0 = url }
        return callback(url)
    }
}

struct FakeHasher: PKCEHashing {
    func sha256(_ data: Data) -> Data { Data("hash-of-\(data.count)".utf8) }
}

struct FixedRandom: RandomBytesGenerating {
    func randomBytes(count: Int) -> Data { Data(repeating: 7, count: count) }
}

final class MockImporter: SourceImporter, @unchecked Sendable {
    let id: String
    let receivedAnchors = Locked<[SyncAnchor?]>([])
    private let result: Result<ImportResult, any Error>

    init(id: String, result: Result<ImportResult, any Error>) {
        self.id = id
        self.result = result
    }

    func importChanges(since anchor: SyncAnchor?) async throws -> ImportResult {
        receivedAnchors.withValue { $0.append(anchor) }
        return try result.get()
    }
}

final class MockStore: CanonicalStore, @unchecked Sendable {
    let anchors = Locked<[String: SyncAnchor]>([:])
    let applied = Locked<[(String, ImportBatch)]>([])
    var deletedDays: Set<LocalDate> = []
    var firstAllDayHeartRates: [DataSource: Date] = [:]
    /// What `stored` answers from; `apply` leaves it alone.
    var contents = ImportBatch()
    let storedQueries = Locked<[RecordKind]>([])
    let storedIntervals = Locked<[DateInterval]>([])

    func anchor(for importerID: String) async throws -> SyncAnchor? { anchors.current[importerID] }

    func firstAllDayHeartRate(of source: DataSource) async throws -> Date? { firstAllDayHeartRates[source] }

    func stored(_ kind: RecordKind, keys: [SourceRef]) async throws -> ImportBatch {
        storedQueries.withValue { $0.append(kind) }
        let wanted = Set(keys)
        var result = ImportBatch()
        result.workouts = contents.workouts.filter { kind == .workout && wanted.contains($0.ref) }
        result.nights = contents.nights.filter { kind == .night && wanted.contains($0.ref) }
        result.activities = contents.activities.filter { kind == .activity && wanted.contains($0.ref) }
        result.vitals = contents.vitals.filter { kind == .vital && wanted.contains($0.ref) }
        result.mindful = contents.mindful.filter { kind == .mindful && wanted.contains($0.ref) }
        result.daylight = contents.daylight.filter { kind == .daylight && wanted.contains($0.ref) }
        return result
    }

    func stored(_ kind: RecordKind, sources: Set<DataSource>, in interval: DateInterval) async throws -> ImportBatch {
        storedQueries.withValue { $0.append(kind) }
        storedIntervals.withValue { $0.append(interval) }
        let inside = { (source: DataSource, date: Date) in sources.contains(source) && date >= interval.start && date < interval.end }
        var result = ImportBatch()
        switch kind {
        case .workout: result.workouts = contents.workouts.filter { inside($0.source, $0.start) }
        case .heartRate: result.heartRates = contents.heartRates.filter { inside($0.source, $0.timestamp) }
        case .night: result.nights = contents.nights.filter { inside($0.source, $0.sleepEnd) }
        case .activity: result.activities = contents.activities.filter { inside($0.ref.source, $0.day.startDate(in: Fixtures.utc)) }
        case .vital: result.vitals = contents.vitals.filter { inside($0.source, $0.date) }
        case .mindful: result.mindful = contents.mindful.filter { inside($0.source, $0.start) }
        case .daylight: result.daylight = contents.daylight.filter { inside($0.source, $0.start) }
        }
        return result
    }

    func apply(_ batch: ImportBatch, anchor: SyncAnchor, importerID: String) async throws -> Set<LocalDate> {
        applied.withValue { $0.append((importerID, batch)) }
        anchors.withValue { $0[importerID] = anchor }
        return deletedDays
    }
}

struct MockGarminClient: GarminConnectClient {
    var summaries: [GarminActivitySummary]
    func activities(since: Date) async throws -> [GarminActivitySummary] { summaries.filter { $0.startTimeGMT >= since } }
    func fitFile(activityID: Int64) async throws -> Data { Data("fit-\(activityID)".utf8) }
}

struct MockFITDecoder: FITDecoding {
    var records: [FITHeartRateRecord]
    func heartRateRecords(from fit: Data) throws -> [FITHeartRateRecord] { records }
}

struct SomeError: Error {}
