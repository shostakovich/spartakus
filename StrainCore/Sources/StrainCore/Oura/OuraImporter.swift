import Foundation

/// Date-window sync: every run re-fetches from the last sync minus `overlapDays` (Oura revises recent days)
/// and replaces everything Oura delivered for that window, which makes it idempotent and catches deletions.
public struct OuraImporter: HistoryBackfilling {
    public let id = "oura"

    private let client: any OuraFetching
    private let timeZone: TimeZone
    private let now: @Sendable () -> Date
    private let initialHistoryDays: Int
    private let overlapDays: Int
    private let heartRateChunkDays: Int
    private let nightHistoryDays: Int
    /// Heart rate of old trainings is fetched in spans this long, only for spans with a training.
    private let workoutHeartRateChunkDays = 30

    /// `nightHistoryDays`: nights and trainings are backfilled this far after the regular sync (see `HistoryBackfill`).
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
        async let spo2 = spo2(from: firstDay, to: lastDay)
        let heartRates = try await fetchHeartRate(window)

        let batch = ImportBatch(
            workouts: OuraMapper.workouts(try await workouts),
            heartRates: OuraMapper.heartRates(heartRates),
            nights: OuraMapper.nights(sleeps: try await sleeps, readiness: try await readiness, spo2: await spo2),
            activities: OuraMapper.activities(try await activity),
            replacing: RecordKind.allCases.map { ReplaceScope(sources: [.ouraAPI], kind: $0, interval: window) }
        )

        // Keeps the backfill progress; a sync without anchor starts the backfill over.
        let tokens = anchor?.tokens ?? [:]
        return ImportResult(batch: batch, anchor: SyncAnchor(tokens: tokens, lastSync: syncTime))
    }

    public func backfillChunk(_ backfill: HistoryBackfill, since anchor: SyncAnchor?) async throws -> ImportResult? {
        guard let anchor, anchor.lastSync != nil else { return nil }
        let today = LocalDate(now(), in: timeZone)
        // Heart rate every five minutes is a lot of requests per year; four weeks per step keep a step short.
        let chunkDays = backfill.kind == .heartRate ? 28 : 365
        guard let range = backfill.nextChunk(tokens: anchor.tokens, today: today, historyDays: nightHistoryDays,
                                             regularHistoryDays: initialHistoryDays, chunkDays: chunkDays) else { return nil }
        let batch = switch backfill.kind {
        case .nights: try await nights(in: range)
        case .trainings: try await trainings(in: range, withHeartRate: !backfill.rereadsRegularWindow(anchor.tokens))
        case .heartRate: try await allDayHeartRate(in: range)
        }
        var next = anchor
        backfill.markCovered(&next.tokens, from: range.lowerBound)
        return ImportResult(batch: batch, anchor: next)
    }

    private func nights(in range: ClosedRange<LocalDate>) async throws -> ImportBatch {
        async let sleeps = client.sleep(from: range.lowerBound, to: range.upperBound)
        async let readiness = client.dailyReadiness(from: range.lowerBound, to: range.upperBound)
        async let spo2 = spo2(from: range.lowerBound, to: range.upperBound)
        let interval = HistoryBackfill.interval(range, in: timeZone)
        let nights = OuraMapper.nights(sleeps: try await sleeps, readiness: try await readiness, spo2: await spo2)
            .filter { interval.contains($0.sleepEnd) }
        return ImportBatch(nights: nights, replacing: [ReplaceScope(sources: [.ouraAPI], kind: .night, interval: interval)])
    }

    /// Everything Oura measured in the range, replacing what is stored there from Oura.
    private func allDayHeartRate(in range: ClosedRange<LocalDate>) async throws -> ImportBatch {
        let interval = HistoryBackfill.interval(range, in: timeZone)
        return ImportBatch(heartRates: OuraMapper.heartRates(try await fetchHeartRate(interval)),
                           replacing: [ReplaceScope(sources: [.ouraAPI], kind: .heartRate, interval: interval)])
    }

    /// Fetched with a day of margin on both sides (Oura files workouts by its own day), kept by start.
    private func trainings(in range: ClosedRange<LocalDate>, withHeartRate: Bool) async throws -> ImportBatch {
        let interval = HistoryBackfill.interval(range, in: timeZone)
        let workouts = OuraMapper.workouts(try await client.workouts(from: range.lowerBound.adding(days: -1), to: range.upperBound.adding(days: 1)))
            .filter { $0.start >= interval.start && $0.start < interval.end }
        let heartRates = withHeartRate ? try await workoutHeartRate(of: workouts, in: interval) : []
        return ImportBatch(workouts: workouts, heartRates: heartRates,
                           replacing: [ReplaceScope(sources: [.ouraAPI], kind: .workout, interval: interval)])
    }

    private func workoutHeartRate(of workouts: [Workout], in interval: DateInterval) async throws -> [HeartRateSample] {
        var samples: [OuraHeartRate] = []
        var spanStart = interval.start
        let end = workouts.map(\.end).max().map { min($0, now()) } ?? interval.start
        while spanStart < end {
            let span = DateInterval(start: spanStart, end: min(end, spanStart.addingTimeInterval(TimeInterval(workoutHeartRateChunkDays) * 86_400)))
            if workouts.contains(where: { $0.interval.intersects(span) }) {
                samples += try await client.heartRate(from: span.start, to: span.end)
            }
            spanStart = span.end
        }
        return WorkoutHeartRate.inside(OuraMapper.heartRates(samples), workouts: workouts)
    }

    /// SpO₂ is optional: without the scope (older connections) or on any error the nights simply lack it.
    private func spo2(from: LocalDate, to: LocalDate) async -> [OuraDailySpO2] {
        (try? await client.dailySpO2(from: from, to: to)) ?? []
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
