import Foundation

/// Date-window sync: every run re-fetches from the last sync minus `overlapDays` (Oura revises recent days)
/// and replaces everything Oura delivered for that window, which makes it idempotent and catches deletions.
public struct OuraImporter: NightBackfilling {
    public let id = "oura"

    private let client: any OuraFetching
    private let timeZone: TimeZone
    private let now: @Sendable () -> Date
    private let initialHistoryDays: Int
    private let overlapDays: Int
    private let heartRateChunkDays: Int
    private let nightHistoryDays: Int

    /// `nightHistoryDays`: sleep and readiness are backfilled this far after the regular sync (see `NightBackfill`).
    public init(client: any OuraFetching, timeZone: TimeZone = .current, initialHistoryDays: Int = 120,
                nightHistoryDays: Int = 10 * 365, overlapDays: Int = 3, heartRateChunkDays: Int = 7,
                now: @escaping @Sendable () -> Date = Date.init) {
        self.client = client
        self.timeZone = timeZone
        self.initialHistoryDays = initialHistoryDays
        self.nightHistoryDays = nightHistoryDays
        self.overlapDays = overlapDays
        self.heartRateChunkDays = heartRateChunkDays
        self.now = now
    }

    public func importChanges(since anchor: SyncAnchor?) async throws -> ImportResult {
        let syncTime = now()
        let today = LocalDate(syncTime, in: timeZone)
        let firstDay = anchor?.lastSync.map { LocalDate($0, in: timeZone).adding(days: -overlapDays) }
            ?? today.adding(days: -initialHistoryDays)
        let lastDay = today.adding(days: 1)
        let window = DateInterval(start: firstDay.startDate(in: timeZone), end: lastDay.adding(days: 1).startDate(in: timeZone))

        async let sleeps = client.sleep(from: firstDay, to: lastDay)
        async let readiness = client.dailyReadiness(from: firstDay, to: lastDay)
        async let workouts = client.workouts(from: firstDay, to: lastDay)
        async let activity = client.dailyActivity(from: firstDay, to: lastDay)
        let heartRates = try await fetchHeartRate(window)

        let batch = ImportBatch(
            workouts: OuraMapper.workouts(try await workouts),
            heartRates: OuraMapper.heartRates(heartRates),
            nights: OuraMapper.nights(sleeps: try await sleeps, readiness: try await readiness),
            activities: OuraMapper.activities(try await activity),
            replacing: RecordKind.allCases.map { ReplaceScope(sources: [.ouraAPI], kind: $0, interval: window) }
        )

        // Keeps the backfill progress; a sync without anchor starts the backfill over.
        let tokens = anchor?.tokens ?? [:]
        return ImportResult(batch: batch, anchor: SyncAnchor(tokens: tokens, lastSync: syncTime))
    }

    public func backfillChunk(since anchor: SyncAnchor?) async throws -> ImportResult? {
        guard let anchor, anchor.lastSync != nil else { return nil }
        let today = LocalDate(now(), in: timeZone)
        guard let range = NightBackfill.nextChunk(tokens: anchor.tokens, today: today, historyDays: nightHistoryDays,
                                                  regularHistoryDays: initialHistoryDays, chunkDays: 365) else { return nil }
        async let sleeps = client.sleep(from: range.lowerBound, to: range.upperBound)
        async let readiness = client.dailyReadiness(from: range.lowerBound, to: range.upperBound)
        let interval = NightBackfill.interval(range, in: timeZone)
        let nights = OuraMapper.nights(sleeps: try await sleeps, readiness: try await readiness).filter { interval.contains($0.sleepEnd) }
        var next = anchor
        NightBackfill.markCovered(&next.tokens, from: range.lowerBound)
        return ImportResult(batch: ImportBatch(nights: nights, replacing: [ReplaceScope(sources: [.ouraAPI], kind: .night, interval: interval)]),
                            anchor: next)
    }

    private func fetchHeartRate(_ window: DateInterval) async throws -> [OuraHeartRate] {
        var samples: [OuraHeartRate] = []
        var chunkStart = window.start
        let end = min(window.end, now())
        while chunkStart < end {
            let chunkEnd = min(end, chunkStart.addingTimeInterval(TimeInterval(heartRateChunkDays) * 86_400))
            samples += try await client.heartRate(from: chunkStart, to: chunkEnd)
            chunkStart = chunkEnd
        }
        return samples
    }
}
