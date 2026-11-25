import Foundation

/// Date-window sync: every run re-fetches from the last sync minus `overlapDays` (Oura revises recent days)
/// and replaces everything Oura delivered for that window, which makes it idempotent and catches deletions.
public struct OuraImporter: SourceImporter {
    public let id = "oura"

    private let client: any OuraFetching
    private let timeZone: TimeZone
    private let now: @Sendable () -> Date
    private let initialHistoryDays: Int
    private let overlapDays: Int
    private let heartRateChunkDays: Int

    public init(client: any OuraFetching, timeZone: TimeZone = .current, initialHistoryDays: Int = 120,
                overlapDays: Int = 3, heartRateChunkDays: Int = 7, now: @escaping @Sendable () -> Date = Date.init) {
        self.client = client
        self.timeZone = timeZone
        self.initialHistoryDays = initialHistoryDays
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
        return ImportResult(batch: batch, anchor: SyncAnchor(lastSync: syncTime))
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
