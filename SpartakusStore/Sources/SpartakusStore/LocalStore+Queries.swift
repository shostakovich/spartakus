import Foundation
import GRDB
import SpartakusCore

extension LocalStore {
    // MARK: Source records

    public func workouts(in interval: DateInterval) async throws -> [Workout] {
        try await read { db in try Self.workouts(db, in: interval) }
    }

    public func heartRates(in interval: DateInterval) async throws -> [HeartRateSample] {
        try await read { db in try Self.heartRates(db, in: interval) }
    }

    public func nights(from first: LocalDate, through last: LocalDate) async throws -> [NightlyRecovery] {
        try await read { db in try Self.nights(db, from: first, through: last) }
    }

    public func allNights() async throws -> [NightlyRecovery] {
        try await read { db in try Self.fetch(db, .night).nights }
    }

    public func vitals(from first: LocalDate, through last: LocalDate) async throws -> [VitalSample] {
        try await read { db in try Self.fetch(db, .vital, where: "day >= ? AND day <= ?", arguments: [first.description, last.description]).vitals }
    }

    public func allVitals() async throws -> [VitalSample] {
        try await read { db in try Self.fetch(db, .vital).vitals }
    }

    public func daylight(from first: LocalDate, through last: LocalDate) async throws -> [DaylightSample] {
        try await read { db in try Self.fetch(db, .daylight, where: "day >= ? AND day <= ?", arguments: [first.description, last.description]).daylight }
    }

    public func activities(on day: LocalDate) async throws -> [DailyActivity] {
        try await read { db in try Self.fetch(db, .activity, where: "day = ?", arguments: [day.description]).activities }
    }

    static func workouts(_ db: Database, in interval: DateInterval) throws -> [Workout] {
        try fetch(db, .workout, where: "\"end\" > ? AND time < ?", arguments: [interval.start.timeIntervalSince1970, interval.end.timeIntervalSince1970]).workouts
    }

    static func nights(_ db: Database, from first: LocalDate, through last: LocalDate) throws -> [NightlyRecovery] {
        try fetch(db, .night, where: "day >= ? AND day <= ?", arguments: [first.description, last.description]).nights
    }

    /// The first heart rate that is not workout heart rate: from that day on, days get a daily load.
    static func allDayHeartRateDay(_ db: Database, timeZone: TimeZone) throws -> LocalDate? {
        try Double.fetchOne(db, sql: "SELECT MIN(firstAllDay) FROM heart_rate_day")
            .map { LocalDate(Date(timeIntervalSince1970: $0), in: timeZone) }
    }

    /// The first heart rate, night or training; training history reaches back before the other two.
    static func earliestDataDay(_ db: Database, timeZone: TimeZone) throws -> LocalDate? {
        let firsts = [
            try Double.fetchOne(db, sql: "SELECT MIN(first) FROM heart_rate_day"),
            try Double.fetchOne(db, sql: "SELECT MIN(time) FROM night"),
            try Double.fetchOne(db, sql: "SELECT MIN(time) FROM workout"),
        ].compactMap { $0 }
        return firsts.min().map { LocalDate(Date(timeIntervalSince1970: $0), in: timeZone) }
    }

    public func earliestDataDay() async throws -> LocalDate? {
        let timeZone = timeZone
        return try await read { db in try Self.earliestDataDay(db, timeZone: timeZone) }
    }

    // MARK: Derived values

    /// Bumped when cached days need a new pass (`hasDerivedMetrics`).
    /// 2: exertion and zones from every heart-rate sample instead of minutes.
    /// 3: exertion from 0 to 100.
    /// 4: trainings store it as `exertion`.
    static let derivedVersion = 4

    public func dailyLoads() async throws -> [(load: DailyLoad, exertion: Double)] {
        try await read { db in try Self.dailyLoads(db).map { ($0.load, $0.exertion) } }
    }

    struct StoredLoad: Sendable {
        var load: DailyLoad
        var exertion: Double
        var nadir: NightNadir?
    }

    static func dailyLoads(_ db: Database) throws -> [StoredLoad] {
        try Row.fetchAll(db, sql: "SELECT day, trimp, exertion, nadir FROM daily_load ORDER BY day").compactMap { row in
            guard let day = LocalDate(isoString: row["day"]) else { return nil }
            let nadir: Data? = row["nadir"]
            return StoredLoad(load: DailyLoad(day: day, trimp: row["trimp"]), exertion: row["exertion"],
                              nadir: nadir.flatMap { Payload.decode(NightNadir.self, $0) })
        }
    }

    public func workoutPeaks() async throws -> [WorkoutPeak] {
        try await read { db in try Self.workoutPeaks(db) }
    }

    static func workoutPeaks(_ db: Database) throws -> [WorkoutPeak] {
        try Row.fetchAll(db, sql: "SELECT day, peak FROM training WHERE peak IS NOT NULL").compactMap { row in
            LocalDate(isoString: row["day"]).map { WorkoutPeak(day: $0, bpm: row["peak"]) }
        }
    }

    /// False until every cached day was computed by the current version.
    public func hasDerivedMetrics() async throws -> Bool {
        try await read { db in
            try ["daily_load", "training"].allSatisfy { table in
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table) WHERE version < ?", arguments: [Self.derivedVersion]) == 0
            }
        }
    }

    public func trainings(from first: LocalDate, through last: LocalDate) async throws -> [Training] {
        try await read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM training WHERE day >= ? AND day <= ? ORDER BY start",
                              arguments: [first.description, last.description]).compactMap { Payload.decode(Training.self, $0) }
        }
    }

    public func allTrainings() async throws -> [Training] {
        try await read { db in try Self.allTrainings(db) }
    }

    static func allTrainings(_ db: Database) throws -> [Training] {
        try Data.fetchAll(db, sql: "SELECT payload FROM training ORDER BY start").compactMap { Payload.decode(Training.self, $0) }
    }

    /// Every cached training with its members' raw values, as JSON.
    public func trainingExport() async throws -> Data {
        let timeZone = timeZone
        let (trainings, recordings) = try await read { db in (try Self.allTrainings(db), try Self.fetch(db, .workout).workouts) }
        return try TrainingExport(trainings: trainings, recordings: recordings, exportedAt: .now, timeZone: timeZone).json()
    }

    /// Recomputes `days`; returns the days whose max heart rate their peaks moved (`LoadRecomputer`).
    @discardableResult
    public func recomputeLoads(days: Set<LocalDate>, engine: MetricsEngine) async throws -> Set<LocalDate> {
        let timeZone = timeZone
        return try await write { db in
            try LoadRecomputer(engine: engine).recompute(days, today: LocalDate(.now, in: timeZone), in: DerivedAccess(db: db, timeZone: timeZone))
        }
    }

    public func dashboard(for day: LocalDate, engine: MetricsEngine) async throws -> Dashboard {
        let timeZone = timeZone
        return try await read { db in
            let access = DerivedAccess(db: db, timeZone: timeZone)
            let input = try access.dayInput(day)
            // Baselines for the HRV status chart (four weeks) and the seven nights on the recovery page.
            let nights = try Self.nights(db, from: day.adding(days: -engine.nightHistoryDays), through: day)
            let loads = try Self.dailyLoads(db).map(\.load).filter { $0.day < day }
            let lastNight = nights.filter { $0.night == day }.max { $0.sleepDuration < $1.sleepDuration }
            let nightHeartRates = try lastNight.map {
                try Self.heartRates(db, in: DateInterval(start: $0.sleepStart, end: max($0.sleepStart, $0.sleepEnd)))
            } ?? []
            return engine.dashboard(day: day, workouts: input.workouts, heartRates: input.heartRates, overrides: try access.overrides(),
                                    nights: nights, loads: loads, workoutPeaks: try Self.workoutPeaks(db), nightHeartRates: nightHeartRates,
                                    hasDayValues: DerivedDays.hasDayValues(day, allDayHeartRateFrom: try Self.allDayHeartRateDay(db, timeZone: timeZone)))
        }
    }

    public func workoutDetail(clusterID: String, day: LocalDate, engine: MetricsEngine) async throws -> WorkoutDetail? {
        let timeZone = timeZone
        return try await read { db in
            let access = DerivedAccess(db: db, timeZone: timeZone)
            let input = try access.dayInput(day)
            return engine.workoutDetail(clusterID: clusterID, workouts: input.workouts, heartRates: input.heartRates,
                                        overrides: try access.overrides(), nights: try Self.nights(db, from: day.adding(days: -31), through: day),
                                        workoutPeaks: try Self.workoutPeaks(db))
        }
    }

    public func clusters(around day: LocalDate, engine: MetricsEngine) async throws -> [WorkoutCluster] {
        let timeZone = timeZone
        return try await read { db in
            let access = DerivedAccess(db: db, timeZone: timeZone)
            return engine.clusters(try access.dayInput(day).workouts, overrides: try access.overrides())
                .filter { $0.localDay(fallback: timeZone) == day }
        }
    }

    /// Everything the impact analysis needs, the whole history; trainings from the cache.
    public func journalInput() async throws -> JournalHistoryInput {
        try await read { db in
            let loads = try Self.dailyLoads(db)
            return JournalHistoryInput(
                nights: try Self.fetch(db, .night).nights, loads: loads.map(\.load),
                workouts: try Self.allTrainings(db).map(JournalWorkout.init),
                mindful: try Self.fetch(db, .mindful).mindful,
                nadirs: Dictionary(loads.compactMap { load in load.nadir.map { (load.load.day, $0) } }, uniquingKeysWith: { first, _ in first }),
                journal: try Self.journal(db)
            )
        }
    }

    // MARK: Measurements

    public func statistics() async throws -> StoreStatistics {
        let url = url
        return try await read { db in
            func count(_ sql: String) throws -> Int { try Int.fetchOne(db, sql: sql) ?? 0 }
            let rows = [
                StoreStatistics.Row(name: "Herzfrequenzwerte", count: try count("SELECT TOTAL(count) FROM heart_rate_day")),
                StoreStatistics.Row(name: "Herzfrequenz-Reihen", count: try count("SELECT COUNT(*) FROM heart_rate_day")),
                StoreStatistics.Row(name: "Aufzeichnungen", count: try count("SELECT COUNT(*) FROM workout")),
                StoreStatistics.Row(name: "Trainings", count: try count("SELECT COUNT(*) FROM training")),
                StoreStatistics.Row(name: "Nächte", count: try count("SELECT COUNT(*) FROM night")),
                StoreStatistics.Row(name: "Tage", count: try count("SELECT COUNT(*) FROM daily_load")),
                StoreStatistics.Row(name: "Vitalwerte", count: try count("SELECT COUNT(*) FROM vital")),
                StoreStatistics.Row(name: "Tageslicht", count: try count("SELECT COUNT(*) FROM daylight")),
                StoreStatistics.Row(name: "Achtsamkeit", count: try count("SELECT COUNT(*) FROM mindful")),
                StoreStatistics.Row(name: "Aktivität", count: try count("SELECT COUNT(*) FROM activity")),
                StoreStatistics.Row(name: "Hochgeladene Tage", count: try count("SELECT COUNT(*) FROM upload_state")),
            ]
            let bytes = url.map { url in
                ["", "-wal", "-shm"].compactMap { suffix in
                    (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false) + suffix)[.size] as? NSNumber)?.int64Value
                }.reduce(0, +)
            } ?? 0
            return StoreStatistics(rows: rows, bytes: bytes)
        }
    }
}

public struct StoreStatistics: Sendable {
    public struct Row: Hashable, Sendable {
        public var name: String
        public var count: Int
    }

    public var rows: [Row]
    /// The database file with its journal files; 0 in memory.
    public var bytes: Int64
}

/// `DerivedStoreAccess` on one transaction.
struct DerivedAccess: DerivedStoreAccess {
    let db: Database
    let timeZone: TimeZone

    func allDayHeartRateDay() throws -> LocalDate? { try LocalStore.allDayHeartRateDay(db, timeZone: timeZone) }

    func trainingDays(from first: LocalDate, through last: LocalDate) throws -> Set<LocalDate> {
        let interval = DateInterval(start: first.startDate(in: timeZone), end: last.adding(days: 1).startDate(in: timeZone))
        var days = Set<LocalDate>()
        for workout in try LocalStore.workouts(db, in: interval) {
            let day = LocalDate(workout.start, in: timeZone)
            days.formUnion([day.adding(days: -1), day, day.adding(days: 1)])
        }
        for day in try String.fetchAll(db, sql: "SELECT DISTINCT day FROM training WHERE day >= ? AND day <= ?",
                                       arguments: [first.description, last.description]) {
            LocalDate(isoString: day).map { _ = days.insert($0) }
        }
        return days
    }

    func nights(from first: LocalDate, through last: LocalDate) throws -> [NightlyRecovery] {
        try LocalStore.nights(db, from: first, through: last)
    }

    func overrides() throws -> [DedupOverride] { try LocalStore.loggedOverrides(db).map(\.override) }

    func workoutPeaks() throws -> [WorkoutPeak] { try LocalStore.workoutPeaks(db) }

    func dayInput(_ day: LocalDate) throws -> (workouts: [Workout], heartRates: [HeartRateSample]) {
        let interval = day.interval(in: timeZone)
        let workouts = try LocalStore.workouts(db, in: DateInterval(start: interval.start.addingTimeInterval(-86_400), end: interval.end.addingTimeInterval(86_400)))
        let start = min(workouts.map(\.start).min() ?? interval.start, interval.start).addingTimeInterval(-900)
        let end = max(workouts.map(\.end).max() ?? interval.end, interval.end)
        return (workouts, try heartRates(in: DateInterval(start: start, end: end)))
    }

    func heartRates(in interval: DateInterval) throws -> [HeartRateSample] { try LocalStore.heartRates(db, in: interval) }

    func usedMaxHeartRates() throws -> [LocalDate: Double] {
        var used: [LocalDate: Double] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT day, maxHeartRate FROM training UNION ALL SELECT day, maxHeartRate FROM daily_load") {
            if let day = LocalDate(isoString: row["day"]) { used[day] = row["maxHeartRate"] }
        }
        return used
    }

    func save(_ derived: DerivedDay) throws {
        let day = derived.day.description
        try db.execute(sql: "DELETE FROM daily_load WHERE day = ?", arguments: [day])
        if let load = derived.load {
            try db.execute(sql: "INSERT INTO daily_load (day, trimp, exertion, peaks, nadir, maxHeartRate, version) VALUES (?, ?, ?, ?, ?, ?, ?)",
                           arguments: [day, load.trimp, load.exertion, try Payload.encode(load.peaks), try load.nadir.map(Payload.encode),
                                       derived.maxHeartRate, LocalStore.derivedVersion])
        }
        try db.execute(sql: "DELETE FROM training WHERE day = ?", arguments: [day])
        for training in derived.trainings {
            try db.execute(sql: "INSERT OR REPLACE INTO training (id, day, start, peak, maxHeartRate, payload, version) VALUES (?, ?, ?, ?, ?, ?, ?)",
                           arguments: [training.id, training.day.description, training.start.timeIntervalSince1970, training.peakHeartRate,
                                       derived.maxHeartRate, try Payload.encode(training), LocalStore.derivedVersion])
        }
    }
}

// MARK: Tracks

extension LocalStore {
    static func save(_ db: Database, _ track: WorkoutTrack) throws {
        guard let first = track.points.first else {
            try deleteTracks(db, where: "workout = ?", arguments: [track.workout.description])
            return
        }
        try db.execute(sql: "DELETE FROM track_deletion WHERE workout = ?", arguments: [track.workout.description])
        try db.execute(sql: "INSERT OR REPLACE INTO track (workout, source, start, latitude, longitude, points) VALUES (?, ?, ?, ?, ?, ?)",
                       arguments: [track.workout.description, track.workout.source.rawValue, first.time.timeIntervalSince1970,
                                   first.latitude, first.longitude, try track.encoded()])
    }

    /// The track of a recording, when it has one.
    /// Removes tracks; those already in iCloud are queued for removal there.
    static func deleteTracks(_ db: Database, where sql: String, arguments: StatementArguments) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO track_deletion (workout) SELECT workout FROM track WHERE uploaded = 1 AND \(sql)",
                       arguments: arguments)
        try db.execute(sql: "DELETE FROM track WHERE \(sql)", arguments: arguments)
    }

    public func track(of workout: SourceRef) async throws -> WorkoutTrack? {
        try await read { db in
            try Data.fetchOne(db, sql: "SELECT points FROM track WHERE workout = ?", arguments: [workout.description])
                .flatMap { try? WorkoutTrack(workout: workout, encoded: $0) }
        }
    }

    /// Where the stored tracks of the recordings start.
    public func trackStarts(_ workouts: [SourceRef]) async throws -> [SourceRef: Coordinate] {
        guard !workouts.isEmpty else { return [:] }
        let byKey = Dictionary(workouts.map { ($0.description, $0) }, uniquingKeysWith: { first, _ in first })
        return try await read { db in
            Dictionary(try Row.fetchAll(db, sql: "SELECT workout, latitude, longitude FROM track WHERE workout IN (\(Self.placeholders(byKey.count)))",
                                        arguments: StatementArguments(Array(byKey.keys))).compactMap { row in
                byKey[row["workout"]].map { ($0, Coordinate(latitude: row["latitude"], longitude: row["longitude"])) }
            }, uniquingKeysWith: { first, _ in first })
        }
    }
}
