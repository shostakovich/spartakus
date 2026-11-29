import Foundation
import GRDB
import SpartakusCore

/// The app's local data: source records, heart rate as series, cached derived values, the journal, goals, the
/// override log and sync state, in one SQLite database.
public final class LocalStore: Sendable {
    let writer: any DatabaseWriter
    /// Local days are computed in it; the device's.
    let timeZone: TimeZone
    /// The database file, for its size; nil in memory.
    let url: URL?

    public init(writer: any DatabaseWriter, url: URL? = nil, timeZone: TimeZone = .current) {
        self.writer = writer
        self.url = url
        self.timeZone = timeZone
    }

    public static func open(at url: URL) throws -> LocalStore {
        LocalStore(writer: try AppDatabase.open(at: url), url: url)
    }

    /// The file isn't a readable database; replacing it is the only way on.
    public static func isDamaged(_ error: any Error) -> Bool {
        guard let error = error as? DatabaseError else { return false }
        return [.SQLITE_CORRUPT, .SQLITE_NOTADB].contains(error.resultCode)
    }

    public static func inMemory(timeZone: TimeZone = .current) throws -> LocalStore {
        LocalStore(writer: try AppDatabase.inMemory(), timeZone: timeZone)
    }

    func read<T: Sendable>(_ body: @Sendable @escaping (Database) throws -> T) async throws -> T {
        try await writer.read(body)
    }

    func write<T: Sendable>(_ body: @Sendable @escaping (Database) throws -> T) async throws -> T {
        try await writer.write(body)
    }
}

// MARK: Payloads

enum Payload {
    static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}

// MARK: Source records

/// One source record as a row of its `RecordTable`.
struct RecordRow {
    var table: RecordTable
    var key: String
    var source: DataSource
    var time: Date
    var day: LocalDate
    var end: Date?
    var payload: Data

    func save(_ db: Database) throws {
        if table == .workout {
            try db.execute(sql: "INSERT OR REPLACE INTO workout (key, source, time, day, \"end\", payload) VALUES (?, ?, ?, ?, ?, ?)",
                           arguments: [key, source.rawValue, time.timeIntervalSince1970, day.description, (end ?? time).timeIntervalSince1970, payload])
        } else {
            try db.execute(sql: "INSERT OR REPLACE INTO \(table.rawValue) (key, source, time, day, payload) VALUES (?, ?, ?, ?, ?)",
                           arguments: [key, source.rawValue, time.timeIntervalSince1970, day.description, payload])
        }
    }
}

extension LocalStore {
    func rows(for batch: ImportBatch) throws -> [RecordRow] {
        var rows: [RecordRow] = []
        for workout in batch.workouts {
            rows.append(RecordRow(table: .workout, key: workout.ref.description, source: workout.source, time: workout.start,
                                  day: LocalDate(workout.start, in: timeZone), end: workout.end, payload: try Payload.encode(workout)))
        }
        for night in batch.nights {
            rows.append(RecordRow(table: .night, key: night.ref.description, source: night.source, time: night.sleepEnd,
                                  day: night.night, payload: try Payload.encode(night)))
        }
        for activity in batch.activities {
            rows.append(RecordRow(table: .activity, key: activity.ref.description, source: activity.ref.source,
                                  time: activity.day.startDate(in: timeZone), day: activity.day, payload: try Payload.encode(activity)))
        }
        for vital in batch.vitals {
            rows.append(RecordRow(table: .vital, key: vital.ref.description, source: vital.source, time: vital.date, day: vital.day,
                                  payload: try Payload.encode(vital)))
        }
        for session in batch.mindful {
            rows.append(RecordRow(table: .mindful, key: session.ref.description, source: session.source, time: session.start,
                                  day: session.day, payload: try Payload.encode(session)))
        }
        for sample in batch.daylight {
            rows.append(RecordRow(table: .daylight, key: sample.ref.description, source: sample.source, time: sample.start,
                                  day: sample.day, payload: try Payload.encode(sample)))
        }
        return rows
    }

    /// Records of `table` matching `sql` (a WHERE clause), decoded into a batch whose list for the table is filled.
    static func fetch(_ db: Database, _ table: RecordTable, where sql: String = "1", arguments: StatementArguments = []) throws -> ImportBatch {
        let payloads = try Data.fetchAll(db, sql: "SELECT payload FROM \(table.rawValue) WHERE \(sql) ORDER BY time", arguments: arguments)
        var batch = ImportBatch()
        switch table {
        case .workout: batch.workouts = payloads.compactMap { Payload.decode(Workout.self, $0) }
        case .night: batch.nights = payloads.compactMap { Payload.decode(NightlyRecovery.self, $0) }
        case .activity: batch.activities = payloads.compactMap { Payload.decode(DailyActivity.self, $0) }
        case .vital: batch.vitals = payloads.compactMap { Payload.decode(VitalSample.self, $0) }
        case .mindful: batch.mindful = payloads.compactMap { Payload.decode(MindfulSession.self, $0) }
        case .daylight: batch.daylight = payloads.compactMap { Payload.decode(DaylightSample.self, $0) }
        }
        return batch
    }

    static func table(for kind: RecordKind) -> RecordTable? {
        switch kind {
        case .workout: .workout
        case .heartRate: nil
        case .night: .night
        case .activity: .activity
        case .vital: .vital
        case .mindful: .mindful
        case .daylight: .daylight
        }
    }

    static func placeholders(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ", ")
    }
}

// MARK: Heart rate series

extension LocalStore {
    /// Every sample inside `interval`, decoded from the series that overlap it.
    static func heartRates(_ db: Database, in interval: DateInterval, sources: Set<DataSource>? = nil) throws -> [HeartRateSample] {
        let start = interval.start.timeIntervalSince1970, end = interval.end.timeIntervalSince1970
        return try series(db, where: "last >= ? AND first < ?", arguments: [start, end], sources: sources)
            .flatMap(\.samples)
            .filter { $0.timestamp >= interval.start && $0.timestamp < interval.end }
    }

    static func series(_ db: Database, where sql: String, arguments: StatementArguments, sources: Set<DataSource>? = nil) throws -> [HeartRateSeries] {
        var arguments = arguments
        var clause = sql
        if let sources {
            clause += " AND source IN (\(placeholders(sources.count)))"
            arguments += StatementArguments(sources.map(\.rawValue).sorted())
        }
        return try Row.fetchAll(db, sql: "SELECT day, source, bundle, series FROM heart_rate_day WHERE \(clause)", arguments: arguments)
            .compactMap { row in
                guard let day = LocalDate(isoString: row["day"]), let source = DataSource(rawValue: row["source"]) else { return nil }
                let bundle: String = row["bundle"]
                let key = HeartRateSeriesKey(day: day, source: source, bundleID: bundle.isEmpty ? nil : bundle)
                return try? HeartRateSeries(key: key, encoded: row["series"])
            }
    }

    static func load(_ db: Database, _ key: HeartRateSeriesKey) throws -> HeartRateSeries {
        let data = try Data.fetchOne(db, sql: "SELECT series FROM heart_rate_day WHERE day = ? AND source = ? AND bundle = ?",
                                     arguments: [key.day.description, key.source.rawValue, key.bundleID ?? ""])
        return try data.map { try HeartRateSeries(key: key, encoded: $0) } ?? HeartRateSeries(key: key)
    }

    static func save(_ db: Database, _ series: HeartRateSeries) throws {
        let arguments: StatementArguments = [series.key.day.description, series.key.source.rawValue, series.key.bundleID ?? ""]
        guard let first = series.first, let last = series.last else {
            try db.execute(sql: "DELETE FROM heart_rate_day WHERE day = ? AND source = ? AND bundle = ?", arguments: arguments)
            return
        }
        try db.execute(sql: """
            INSERT OR REPLACE INTO heart_rate_day (day, source, bundle, first, last, firstAllDay, count, series)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: arguments + [first.timeIntervalSince1970, last.timeIntervalSince1970,
                                         series.firstAllDay?.timeIntervalSince1970, series.points.count, try series.encoded()])
    }

    /// Adds the samples to their series; a sample at a time already stored replaces it.
    static func merge(_ db: Database, _ samples: [HeartRateSample]) throws {
        for (key, points) in HeartRateSeries.grouped(samples) {
            var series = try load(db, key)
            series.merge(points)
            try save(db, series)
        }
    }
}
