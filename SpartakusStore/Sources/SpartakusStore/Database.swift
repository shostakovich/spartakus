import Foundation
import GRDB

/// Opens the database and keeps its schema. A file uses a pool, so the screen reads while a sync writes; memory
/// (the demo, tests) uses a queue.
public enum AppDatabase {
    public static func open(at url: URL) throws -> DatabasePool {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let pool = try DatabasePool(path: url.path(percentEncoded: false), configuration: configuration)
        try migrator.migrate(pool)
        return pool
    }

    public static func inMemory() throws -> DatabaseQueue {
        let queue = try DatabaseQueue(configuration: configuration)
        try migrator.migrate(queue)
        return queue
    }

    private static var configuration: Configuration {
        var configuration = Configuration()
        configuration.label = "de.rocu.spartakus.store"
        configuration.qos = .userInitiated
        return configuration
    }

    /// Every table keeps the record as JSON (`payload`) next to the columns it is looked up by. Heart rate is one
    /// series per UTC day, source and app (`HeartRateSeries`), not one row per sample.
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            // Recordings, nights and the rest, keyed by `SourceRef.description`. `time` is what windows and replace
            // scopes go by: a workout's start, a night's wake-up, an activity's day start, a vital's date, a
            // mindful session's or daylight sample's start. `day` is the local day the record belongs to.
            for table in RecordTable.allCases {
                try db.create(table: table.rawValue) { t in
                    t.primaryKey("key", .text)
                    t.column("source", .text).notNull()
                    t.column("time", .double).notNull()
                    t.column("day", .text).notNull()
                    if table == .workout { t.column("end", .double).notNull() }
                    t.column("payload", .blob).notNull()
                }
                try db.create(index: "\(table.rawValue)_time", on: table.rawValue, columns: ["time"])
                try db.create(index: "\(table.rawValue)_source_time", on: table.rawValue, columns: ["source", "time"])
                try db.create(index: "\(table.rawValue)_day", on: table.rawValue, columns: ["day"])
            }

            try db.create(table: "heart_rate_day") { t in
                t.column("day", .text).notNull()
                t.column("source", .text).notNull()
                t.column("bundle", .text).notNull()
                t.column("first", .double).notNull()
                t.column("last", .double).notNull()
                t.column("firstAllDay", .double)
                t.column("count", .integer).notNull()
                t.column("series", .blob).notNull()
                t.primaryKey(["day", "source", "bundle"])
            }
            try db.create(index: "heart_rate_day_span", on: "heart_rate_day", columns: ["first", "last"])
            try db.create(index: "heart_rate_day_all_day", on: "heart_rate_day", columns: ["source", "firstAllDay"])

            try db.create(table: "daily_load") { t in
                t.primaryKey("day", .text)
                t.column("trimp", .double).notNull()
                t.column("strain", .double).notNull()
                t.column("peaks", .blob).notNull()
                t.column("nadir", .blob)
                t.column("maxHeartRate", .double).notNull()
                t.column("version", .integer).notNull()
            }
            try db.create(table: "training") { t in
                t.primaryKey("id", .text)
                t.column("day", .text).notNull().indexed()
                t.column("start", .double).notNull().indexed()
                t.column("peak", .double)
                t.column("maxHeartRate", .double).notNull()
                t.column("payload", .blob).notNull()
            }

            try db.create(table: "anchor") { t in
                t.primaryKey("importer", .text)
                t.column("payload", .blob).notNull()
            }
            try db.create(table: "upload_state") { t in
                t.primaryKey("day", .text)
                t.column("hash", .text).notNull()
            }
            for table in ["journal_entry", "journal_tag", "goal"] {
                try db.create(table: table) { t in
                    t.primaryKey("id", .text)
                    t.column("payload", .blob).notNull()
                }
            }
            try db.create(table: "override_log") { t in
                t.primaryKey("id", .text)
                t.column("createdAt", .double).notNull()
                t.column("payload", .blob).notNull()
            }
        }
        migrator.registerMigration("v2-tracks") { db in
            // One GPS track per recording, kept apart from it and read only when a training is opened.
            try db.create(table: "track") { t in
                t.primaryKey("workout", .text)
                t.column("source", .text).notNull()
                t.column("start", .double).notNull()
                t.column("latitude", .double).notNull()
                t.column("longitude", .double).notNull()
                t.column("points", .blob).notNull()
            }
        }
        migrator.registerMigration("v3-packages-v2") { db in
            // Day packages version 2 go to a new zone: every day is uploaded again there.
            try db.execute(sql: "DELETE FROM upload_state")
            try db.alter(table: "track") { t in
                t.add(column: "uploaded", .boolean).notNull().defaults(to: false)
            }
        }
        migrator.registerMigration("v4-track-deletions") { db in
            // Uploaded tracks whose recording went away, to remove from iCloud.
            try db.create(table: "track_deletion") { t in
                t.primaryKey("workout", .text)
            }
        }
        migrator.registerMigration("v5-training-version") { db in
            // Days before all-day heart rate have trainings but no daily load to carry the version.
            try db.alter(table: "training") { t in
                t.add(column: "version", .integer).notNull().defaults(to: 0)
            }
        }
        migrator.registerMigration("v6-exertion") { db in
            try db.alter(table: "daily_load") { t in
                t.rename(column: "strain", to: "exertion")
            }
        }
        return migrator
    }
}

/// The tables of source records other than heart rate.
enum RecordTable: String, CaseIterable {
    case workout, night, activity, vital, mindful, daylight
}
