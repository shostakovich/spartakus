import Foundation
import OSLog
import SpartakusStore
import SpartakusCore
import SwiftData

/// The SwiftData store of versions before the SQLite database. Everything imported can be imported again; the
/// journal, goals and overrides can't, so they are copied over once. The old files are only ever
/// read through a copy, and after the copy checked out they are moved aside, never deleted.
enum LegacyStore {
    static let defaultURL = URL.applicationSupportDirectory.appending(path: "default.store")
    private static let suffixes = ["", "-shm", "-wal"]
    private static let log = Logger(subsystem: "de.rocu.spartakus", category: "store")

    struct Contents: Sendable {
        var journal: Journal
        var goals: GoalSet
        var overrides: [LoggedOverride]
    }

    static var exists: Bool { exists(at: defaultURL) }

    static func exists(at url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    /// Copies the old store into `store`, checks that every value arrived, then moves the old files aside.
    /// Throws (and moves nothing) when the old store can't be read or a value is missing. The upload state isn't
    /// copied: it describes day packages version 1, and every day goes up again as version 2.
    static func migrate(into store: LocalStore, from url: URL = defaultURL) async throws {
        guard exists(at: url) else { return }
        let old = try read(url)
        _ = try await store.merge(journal: old.journal)
        _ = try await store.merge(goals: old.goals)
        _ = try await store.mergeOverrides(old.overrides)

        // Merging the old values into what the database now holds must add nothing.
        let journal = try await store.journal(), goals = try await store.goals()
        let overrideIDs = Set(try await store.loggedOverrides().map(\.id))
        guard Journal.merge(journal, old.journal) == journal, GoalSet.merge(goals, old.goals) == goals,
              Set(old.overrides.map(\.id)).isSubset(of: overrideIDs) else {
            throw MigrationError.incomplete
        }
        try moveAside(url)
        log.info("Moved the SwiftData store aside: \(old.journal.entries.count) journal days, \(old.goals.goals.count) goals, \(old.overrides.count) overrides.")
    }

    enum MigrationError: Error {
        case incomplete
    }

    /// Opens a copy, so SwiftData can migrate its schema there and the original stays as it was.
    private static func read(_ url: URL) throws -> Contents {
        let copy = FileManager.default.temporaryDirectory.appending(path: "legacy-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: copy) }
        for suffix in suffixes {
            let file = URL(filePath: url.path(percentEncoded: false) + suffix)
            if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
                try FileManager.default.copyItem(at: file, to: copy.appending(path: file.lastPathComponent))
            }
        }
        let schema = Schema(PersistenceModels.models)
        let configuration = ModelConfiguration(schema: schema, url: copy.appending(path: url.lastPathComponent), cloudKitDatabase: .none)
        let context = ModelContext(try ModelContainer(for: schema, configurations: configuration))
        let overrides = try context.fetch(FetchDescriptor<OverrideRecord>(sortBy: [SortDescriptor(\.sequence)])).compactMap { record -> LoggedOverride? in
            guard let override = record.override else { return nil }
            // Records from before iCloud sync had no id; the old store gave them one on its first read.
            return LoggedOverride(id: record.uuid ?? "legacy-\(record.sequence)-\(record.createdAt.timeIntervalSince1970)",
                                  createdAt: record.createdAt, override: override)
        }
        return Contents(
            journal: Journal(entries: try context.fetch(FetchDescriptor<JournalEntryRecord>()).compactMap(\.entry),
                             customTags: try context.fetch(FetchDescriptor<JournalTagRecord>()).compactMap(\.tag)),
            goals: GoalSet(try context.fetch(FetchDescriptor<GoalRecord>()).compactMap(\.goal)),
            overrides: overrides
        )
    }

    private static func moveAside(_ url: URL) throws {
        let folder = url.deletingLastPathComponent().appending(path: "SwiftData-\(Int(Date().timeIntervalSince1970))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for suffix in suffixes {
            let file = URL(filePath: url.path(percentEncoded: false) + suffix)
            if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
                try FileManager.default.moveItem(at: file, to: folder.appending(path: file.lastPathComponent))
            }
        }
    }
}

#if DEBUG
extension LegacyStore {
    /// `--demo --legacy-store-check`: writes an old store with a journal day, goal and override into a temporary folder,
    /// migrates it into a database in memory and prints whether everything arrived and the old files moved aside.
    static func selfCheck() async -> String {
        let folder = FileManager.default.temporaryDirectory.appending(path: "legacy-check-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: "default.store")
            let day = LocalDate(year: 2026, month: 11, day: 20)
            let entry = JournalEntry(day: day, tags: ["alcohol"], confirmed: true, modifiedAt: Date(timeIntervalSince1970: 1_790_000_000))
            let goal = Goal(measure: .daylight, filter: .all, target: 60, period: .day,
                            createdAt: Date(timeIntervalSince1970: 1_790_000_000), modifiedAt: Date(timeIntervalSince1970: 1_790_000_000))
            let override = DedupOverride.merge([SourceRef(source: .appleWatch, recordID: "a"), SourceRef(source: .ouraAPI, recordID: "b")])
            do {
                let schema = Schema(PersistenceModels.models)
                let context = ModelContext(try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)))
                context.insert(try JournalEntryRecord(entry))
                context.insert(try GoalRecord(goal))
                context.insert(try OverrideRecord(sequence: 1, override: override))
                context.insert(UploadedPackageRecord(day: day, contentHash: "abc"))
                try context.save()
            }
            let store = try LocalStore.inMemory()
            try await migrate(into: store, from: url)
            let journal = try await store.journal(), goals = try await store.goals()
            let overrides = try await store.loggedOverrides()
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
            let moved = !exists(at: url) && leftovers.contains { $0.hasPrefix("SwiftData-") }
            let ok = journal.entry(on: day) == entry && goals.goal(id: goal.id) == goal && overrides.map(\.override) == [override] && moved
            return ok ? "legacy-store-check: ok" : "legacy-store-check: FAILED journal=\(journal.entry(on: day) == entry) goal=\(goals.goal(id: goal.id) == goal) overrides=\(overrides.count) moved=\(moved)"
        } catch {
            return "legacy-store-check: FAILED \(error)"
        }
    }
}
#endif
