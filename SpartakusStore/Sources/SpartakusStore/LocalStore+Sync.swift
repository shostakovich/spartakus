import Foundation
import GRDB
import SpartakusCore

extension LocalStore: CanonicalStore {
    public func anchor(for importerID: String) async throws -> SyncAnchor? {
        try await read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM anchor WHERE importer = ?", arguments: [importerID])
                .flatMap { Payload.decode(SyncAnchor.self, $0) }
        }
    }

    public func firstAllDayHeartRate(of source: DataSource) async throws -> Date? {
        try await read { db in
            try Double.fetchOne(db, sql: "SELECT MIN(firstAllDay) FROM heart_rate_day WHERE source = ?", arguments: [source.rawValue])
                .map(Date.init(timeIntervalSince1970:))
        }
    }

    public func stored(_ kind: RecordKind, sources: Set<DataSource>, in interval: DateInterval) async throws -> ImportBatch {
        try await read { db in
            guard let table = Self.table(for: kind) else {
                return ImportBatch(heartRates: try Self.heartRates(db, in: interval, sources: sources))
            }
            return try Self.fetch(db, table, where: "source IN (\(Self.placeholders(sources.count))) AND time >= ? AND time < ?",
                                  arguments: StatementArguments(sources.map(\.rawValue).sorted()) + [interval.start.timeIntervalSince1970, interval.end.timeIntervalSince1970])
        }
    }

    public func stored(_ kind: RecordKind, keys: [SourceRef]) async throws -> ImportBatch {
        guard let table = Self.table(for: kind), !keys.isEmpty else { return ImportBatch() }
        let keys = keys.map(\.description)
        return try await read { db in
            var batch = ImportBatch()
            // SQLite limits the number of bound values per statement.
            for start in stride(from: 0, to: keys.count, by: 500) {
                let chunk = Array(keys[start..<min(start + 500, keys.count)])
                batch.append(try Self.fetch(db, table, where: "key IN (\(Self.placeholders(chunk.count)))", arguments: StatementArguments(chunk)))
            }
            return batch
        }
    }

    /// Replace scopes, deletions and upserts in one transaction, with the anchor. Returns the days touched by
    /// records that went away.
    public func apply(_ batch: ImportBatch, anchor: SyncAnchor, importerID: String) async throws -> Set<LocalDate> {
        let rows = try rows(for: batch)
        let anchorPayload = try Payload.encode(anchor)
        let timeZone = timeZone
        return try await write { db in
            var touched = Set<LocalDate>()
            for scope in batch.replacing {
                touched.formUnion(try Self.replace(db, scope, keeping: batch, timeZone: timeZone))
            }
            for deletion in batch.deleted {
                touched.formUnion(try Self.delete(db, deletion, timeZone: timeZone))
            }
            for row in rows { try row.save(db) }
            try Self.merge(db, batch.heartRates)
            for track in batch.tracks { try Self.save(db, track) }
            try db.execute(sql: "INSERT OR REPLACE INTO anchor (importer, payload) VALUES (?, ?)", arguments: [importerID, anchorPayload])
            return touched
        }
    }

    /// Removes what `scope` covers and the batch doesn't deliver again.
    static func replace(_ db: Database, _ scope: ReplaceScope, keeping batch: ImportBatch, timeZone: TimeZone) throws -> Set<LocalDate> {
        let start = scope.interval.start.timeIntervalSince1970, end = scope.interval.end.timeIntervalSince1970
        guard let table = table(for: scope.kind) else {
            let keep = Dictionary(grouping: batch.heartRates, by: HeartRateSeriesKey.init)
                .mapValues { Set($0.map { HeartRateSeries.Point($0).milliseconds }) }
            var touched = Set<LocalDate>()
            for var series in try series(db, where: "last >= ? AND first < ?", arguments: [start, end], sources: scope.sources) {
                let removed = series.remove(in: scope.interval, keeping: keep[series.key] ?? [])
                guard !removed.isEmpty else { continue }
                touched.formUnion(removed.map { LocalDate($0.date, in: timeZone) })
                try save(db, series)
            }
            return touched
        }
        let keep = Set(keys(of: scope.kind, in: batch))
        let sources = scope.sources.map(\.rawValue).sorted()
        let rows = try Row.fetchAll(db, sql: """
            SELECT key, day, payload FROM \(table.rawValue)
            WHERE source IN (\(placeholders(sources.count))) AND time >= ? AND time < ?
            """, arguments: StatementArguments(sources) + [start, end])
        var touched = Set<LocalDate>()
        for row in rows where !keep.contains(row["key"]) {
            touched.formUnion(touchedDays(table, row, timeZone: timeZone))
            try db.execute(sql: "DELETE FROM \(table.rawValue) WHERE key = ?", arguments: [row["key"] as String])
            if table == .workout { try Self.deleteTracks(db, where: "workout = ?", arguments: [row["key"] as String]) }
        }
        return touched
    }

    /// HealthKit only reports a deleted record's UUID. Heart rate has no UUIDs in a series; a sync re-reads its
    /// recent window when Health reports deleted heart rate.
    static func delete(_ db: Database, _ deletion: Deletion, timeZone: TimeZone) throws -> Set<LocalDate> {
        let keys = deletion.sources.map { SourceRef(source: $0, recordID: deletion.recordID).description }
        var touched = Set<LocalDate>()
        for table in RecordTable.allCases {
            let rows = try Row.fetchAll(db, sql: "SELECT key, day, payload FROM \(table.rawValue) WHERE key IN (\(placeholders(keys.count)))",
                                        arguments: StatementArguments(keys))
            for row in rows {
                touched.formUnion(touchedDays(table, row, timeZone: timeZone))
                try db.execute(sql: "DELETE FROM \(table.rawValue) WHERE key = ?", arguments: [row["key"] as String])
                if table == .workout { try Self.deleteTracks(db, where: "workout = ?", arguments: [row["key"] as String]) }
            }
        }
        return touched
    }

    /// The days a removed record changes: a workout's start day and its own local day, the day of anything else.
    private static func touchedDays(_ table: RecordTable, _ row: Row, timeZone: TimeZone) -> Set<LocalDate> {
        guard let day = LocalDate(isoString: row["day"]) else { return [] }
        switch table {
        case .workout:
            let workout = Payload.decode(Workout.self, row["payload"])
            return Set([day] + [workout?.localDay(fallback: timeZone)].compactMap { $0 })
        case .night, .activity, .vital, .mindful, .daylight:
            return [day]
        }
    }

    private static func keys(of kind: RecordKind, in batch: ImportBatch) -> [String] {
        switch kind {
        case .workout: batch.workouts.map(\.ref.description)
        case .heartRate: batch.heartRates.map(\.ref.description)
        case .night: batch.nights.map(\.ref.description)
        case .activity: batch.activities.map(\.ref.description)
        case .vital: batch.vitals.map(\.ref.description)
        case .mindful: batch.mindful.map(\.ref.description)
        case .daylight: batch.daylight.map(\.ref.description)
        }
    }

    // MARK: Sources

    /// Everything of `source`, for disconnecting Oura with its data. Returns the local days that had any.
    @discardableResult
    public func deleteAll(of source: DataSource) async throws -> Set<LocalDate> {
        let timeZone = timeZone
        return try await write { db in
            var days = Set<LocalDate>()
            for table in RecordTable.allCases {
                days.formUnion(try String.fetchAll(db, sql: "SELECT DISTINCT day FROM \(table.rawValue) WHERE source = ?",
                                                   arguments: [source.rawValue]).compactMap(LocalDate.init(isoString:)))
            }
            for row in try Row.fetchAll(db, sql: "SELECT first, last FROM heart_rate_day WHERE source = ?", arguments: [source.rawValue]) {
                let first = Date(timeIntervalSince1970: row["first"]), last = Date(timeIntervalSince1970: row["last"])
                days.formUnion(LocalDate.range(LocalDate(first, in: timeZone), through: LocalDate(last, in: timeZone)))
            }
            for table in RecordTable.allCases {
                try db.execute(sql: "DELETE FROM \(table.rawValue) WHERE source = ?", arguments: [source.rawValue])
            }
            try db.execute(sql: "DELETE FROM heart_rate_day WHERE source = ?", arguments: [source.rawValue])
            try Self.deleteTracks(db, where: "source = ?", arguments: [source.rawValue])
            // A recompute only reaches back to the earliest data left, so older trainings would stay cached.
            if let first = try Self.earliestDataDay(db, timeZone: timeZone) {
                try db.execute(sql: "DELETE FROM training WHERE day < ?", arguments: [first.description])
            } else {
                try db.execute(sql: "DELETE FROM training")
            }
            return days
        }
    }
}
