import Foundation
import GRDB
import SpartakusCore

/// What every device writes and shares through iCloud key-value storage: the journal, goals and the override log.
/// None of it can be imported again, so merges only ever add.
extension LocalStore {
    // MARK: Journal

    public func journal() async throws -> Journal {
        try await read { db in try Self.journal(db) }
    }

    static func journal(_ db: Database) throws -> Journal {
        Journal(entries: try Data.fetchAll(db, sql: "SELECT payload FROM journal_entry").compactMap { Payload.decode(JournalEntry.self, $0) },
                customTags: try Data.fetchAll(db, sql: "SELECT payload FROM journal_tag").compactMap { Payload.decode(JournalTag.self, $0) })
    }

    /// Stores the merge of the local journal and `other`. Returns the merged journal.
    @discardableResult
    public func merge(journal other: Journal) async throws -> Journal {
        try await write { db in
            let local = try Self.journal(db)
            let merged = Journal.merge(local, other)
            guard merged != local else { return local }
            for (day, entry) in merged.entries where local.entry(on: day) != entry {
                try db.execute(sql: "INSERT OR REPLACE INTO journal_entry (id, payload) VALUES (?, ?)", arguments: [day.description, try Payload.encode(entry)])
            }
            for (id, tag) in merged.customTags where local.customTags[id] != tag {
                try db.execute(sql: "INSERT OR REPLACE INTO journal_tag (id, payload) VALUES (?, ?)", arguments: [id, try Payload.encode(tag)])
            }
            return merged
        }
    }

    // MARK: Goals

    public func goals() async throws -> GoalSet {
        try await read { db in try Self.goals(db) }
    }

    static func goals(_ db: Database) throws -> GoalSet {
        GoalSet(try Data.fetchAll(db, sql: "SELECT payload FROM goal").compactMap { Payload.decode(Goal.self, $0) })
    }

    /// Stores the merge of the local goals and `other`. Returns the merged goals.
    @discardableResult
    public func merge(goals other: GoalSet) async throws -> GoalSet {
        try await write { db in
            let local = try Self.goals(db)
            let merged = GoalSet.merge(local, other)
            guard merged != local else { return local }
            for (id, goal) in merged.goals where local.goal(id: id) != goal {
                try db.execute(sql: "INSERT OR REPLACE INTO goal (id, payload) VALUES (?, ?)", arguments: [id, try Payload.encode(goal)])
            }
            return merged
        }
    }

    // MARK: Overrides

    /// Ordered by creation time and id, the same order on every device.
    public func loggedOverrides() async throws -> [LoggedOverride] {
        try await read { db in try Self.loggedOverrides(db) }
    }

    static func loggedOverrides(_ db: Database) throws -> [LoggedOverride] {
        OverrideLog.merge(try Data.fetchAll(db, sql: "SELECT payload FROM override_log").compactMap { Payload.decode(LoggedOverride.self, $0) }, [])
    }

    public func addOverride(_ override: DedupOverride) async throws {
        try await insert([LoggedOverride(id: UUID().uuidString, createdAt: .now, override: override)])
    }

    /// Adds overrides made on other devices. Returns true when something was new.
    public func mergeOverrides(_ remote: [LoggedOverride]) async throws -> Bool {
        try await write { db in
            let known = Set(try String.fetchAll(db, sql: "SELECT id FROM override_log"))
            let new = remote.filter { !known.contains($0.id) }
            for entry in new { try Self.insert(db, entry) }
            return !new.isEmpty
        }
    }

    private func insert(_ entries: [LoggedOverride]) async throws {
        try await write { db in for entry in entries { try Self.insert(db, entry) } }
    }

    private static func insert(_ db: Database, _ entry: LoggedOverride) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO override_log (id, createdAt, payload) VALUES (?, ?, ?)",
                       arguments: [entry.id, entry.createdAt.timeIntervalSince1970, try Payload.encode(entry)])
    }
}

// MARK: Day packages

extension LocalStore: PackageSourceData {
    public func dayRecords(for day: LocalDate, timeZone: TimeZone) async throws -> DayRecords {
        let interval = day.interval(in: timeZone)
        let start = interval.start.timeIntervalSince1970, end = interval.end.timeIntervalSince1970
        return try await read { db in
            let byDay = { (table: RecordTable) in try Self.fetch(db, table, where: "day = ?", arguments: [day.description]) }
            return DayRecords(
                workouts: try Self.workouts(db, in: interval),
                nights: try Self.fetch(db, .night, where: "time >= ? AND time < ?", arguments: [start, end]).nights,
                activities: try byDay(.activity).activities,
                heartRates: try Self.heartRates(db, in: interval),
                vitals: try byDay(.vital).vitals,
                mindful: try byDay(.mindful).mindful,
                daylight: try byDay(.daylight).daylight
            )
        }
    }

    /// From the first day any table a package reads has data, to today.
    public func dataDays() async throws -> ClosedRange<LocalDate>? {
        let timeZone = timeZone
        return try await read { db in
            let today = LocalDate(.now, in: timeZone)
            let firsts = try [Self.earliestDataDay(db, timeZone: timeZone)] + [RecordTable.activity, .vital, .mindful, .daylight].map { table in
                try String.fetchOne(db, sql: "SELECT MIN(day) FROM \(table.rawValue)").flatMap(LocalDate.init(isoString:))
            }
            return firsts.compactMap { $0 }.min().map { min($0, today)...today }
        }
    }

    public func uploadedHashes() async throws -> [LocalDate: String] {
        try await read { db in
            Dictionary(try Row.fetchAll(db, sql: "SELECT day, hash FROM upload_state").compactMap { row in
                LocalDate(isoString: row["day"]).map { ($0, row["hash"] as String) }
            }, uniquingKeysWith: { _, last in last })
        }
    }

    public func setUploadedHashes(_ hashes: [LocalDate: String]) async throws {
        try await write { db in
            for (day, hash) in hashes {
                try db.execute(sql: "INSERT OR REPLACE INTO upload_state (day, hash) VALUES (?, ?)", arguments: [day.description, hash])
            }
        }
    }

    /// Full resync: every day counts as never uploaded and goes up again, in portions; so do the tracks.
    public func resetUploadedHashes() async throws {
        try await write { db in
            try db.execute(sql: "DELETE FROM upload_state")
            try db.execute(sql: "UPDATE track SET uploaded = 0")
        }
    }

    public func pendingTracks(limit: Int) async throws -> [WorkoutTrack] {
        try await read { db in
            try Row.fetchAll(db, sql: "SELECT workout, points FROM track WHERE uploaded = 0 ORDER BY start DESC LIMIT ?", arguments: [limit])
                .compactMap { row in
                    guard let ref = SourceRef(string: row["workout"]) else { return nil }
                    return try? WorkoutTrack(workout: ref, encoded: row["points"])
                }
        }
    }

    public func markTracksUploaded(_ workouts: [SourceRef]) async throws {
        try await write { db in
            for workout in workouts {
                try db.execute(sql: "UPDATE track SET uploaded = 1 WHERE workout = ?", arguments: [workout.description])
            }
        }
    }

    public func deletedTracks(limit: Int) async throws -> [SourceRef] {
        try await read { db in
            try String.fetchAll(db, sql: "SELECT workout FROM track_deletion LIMIT ?", arguments: [limit]).compactMap(SourceRef.init(string:))
        }
    }

    public func markTracksDeleted(_ workouts: [SourceRef]) async throws {
        try await write { db in
            for workout in workouts {
                try db.execute(sql: "DELETE FROM track_deletion WHERE workout = ?", arguments: [workout.description])
            }
        }
    }

    /// A track fetched from iCloud on a receiver: stored like an imported one, never uploaded from here.
    public func save(fetched track: WorkoutTrack) async throws {
        try await write { db in
            try Self.save(db, track)
            try db.execute(sql: "UPDATE track SET uploaded = 1 WHERE workout = ?", arguments: [track.workout.description])
        }
    }
}
