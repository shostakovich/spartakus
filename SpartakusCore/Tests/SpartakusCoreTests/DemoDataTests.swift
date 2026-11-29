import Foundation
import Testing
@testable import SpartakusCore

/// Runs the demo data through the engine the way the app's store does.
struct DemoPipeline {
    let data: DemoData
    let engine: MetricsEngine
    let today: LocalDate
    let loads: [DailyLoad]
    let peaks: [WorkoutPeak]
    let nadirs: [LocalDate: NightNadir]
    /// The trainings the store would cache, one day at a time.
    let trainings: [Training]

    init(now: Date = Fixtures.date("2026-11-28T12:30:00+01:00")) {
        let zone = Fixtures.berlin
        let data = DemoData(now: now, timeZone: zone)
        let engine = MetricsEngine(settings: data.settings, timeZone: zone)
        let today = LocalDate(now, in: zone)
        let batch = data.batch
        let resolved = engine.resolvedNights(batch.nights)
        let first = LocalDate(batch.heartRates.map(\.timestamp).min()!, in: zone)

        var loads: [DailyLoad] = []
        var peaks: [WorkoutPeak] = []
        var nadirs: [LocalDate: NightNadir] = [:]
        var trainings: [Training] = []
        for day in LocalDate.range(first, through: today) {
            let interval = day.interval(in: zone)
            let window = DateInterval(start: interval.start.addingTimeInterval(-86_400), end: interval.end.addingTimeInterval(86_400))
            let result = engine.compute(day: day, workouts: batch.workouts.filter { window.intersects($0.interval) },
                                        heartRates: batch.heartRates.filter { window.contains($0.timestamp) }, overrides: [],
                                        bounds: engine.bounds(nights: resolved, asOf: day, workoutPeaks: peaks))
            loads.append(DailyLoad(day: day, trimp: result.exertion.trimp))
            trainings += result.workouts.map(\.training)
            peaks += engine.workoutPeaks(result)
            if let night = resolved.first(where: { $0.night == day }) {
                let sleep = DateInterval(start: night.recovery.sleepStart, end: night.recovery.sleepEnd)
                nadirs[day] = engine.nightNadir(night, heartRates: batch.heartRates.filter { sleep.contains($0.timestamp) })
            }
        }
        self.data = data
        self.engine = engine
        self.today = today
        self.loads = loads
        self.peaks = peaks
        self.nadirs = nadirs
        self.trainings = trainings
    }

    var dashboard: Dashboard {
        let batch = data.batch
        let lastNight = batch.nights.filter { $0.night == today && !$0.isNap }.max { $0.sleepDuration < $1.sleepDuration }
        let sleep = lastNight.map { DateInterval(start: $0.sleepStart, end: $0.sleepEnd) }
        return engine.dashboard(day: today, workouts: batch.workouts, heartRates: batch.heartRates, overrides: [],
                                nights: batch.nights, loads: loads.filter { $0.day < today }, workoutPeaks: peaks,
                                nightHeartRates: sleep.map { window in batch.heartRates.filter { window.contains($0.timestamp) } } ?? [])
    }

    var insights: JournalInsights {
        insights(workouts: trainings.map(JournalWorkout.init))
    }

    func insights(workouts: [JournalWorkout]) -> JournalInsights {
        engine.journalInsights(JournalHistoryInput(
            nights: data.batch.nights, loads: loads, workouts: workouts,
            mindful: data.batch.mindful, nadirs: nadirs, journal: data.journal
        ))
    }
}

@Suite("Demo data")
struct DemoDataTests {
    private let pipeline = DemoPipeline()

    /// The journal reads the cached trainings instead of clustering every recording of the history again.
    @Test func journalFromCachedTrainingsMatchesJournalFromClusters() {
        let clusters = pipeline.engine.clusters(pipeline.data.batch.workouts, overrides: [])
            .map { JournalWorkout($0, timeZone: pipeline.engine.timeZone) }
        let fromClusters = pipeline.insights(workouts: clusters)

        #expect(!pipeline.trainings.isEmpty)
        #expect(Set(pipeline.trainings.map(JournalWorkout.init)) == Set(clusters.filter { $0.day <= pipeline.today }))
        #expect(pipeline.insights.autoTags == fromClusters.autoTags)
        // The analysis sums over sets, so the same input gives the same values only up to rounding, and tags with
        // the same difference come in dictionary order.
        #expect(Self.rounded(pipeline.insights.impacts) == Self.rounded(fromClusters.impacts))
        #expect(pipeline.insights.facts == fromClusters.facts)
    }

    private static func rounded(_ impacts: [ImpactMetric: [TagImpact]]) -> [ImpactMetric: Set<String>] {
        impacts.mapValues { list in
            Set(list.map { impact in
                let value = { (number: Double?) in number.map { String(format: "%.6f", $0) } ?? "–" }
                return "\(impact.tag) \(impact.withCount)/\(impact.withoutCount) \(impact.status) \(value(impact.meanWith)) \(value(impact.difference))"
            })
        }
    }

    /// `--demo --jump`: a beta blocker four nights old and not entered shows as a resting heart rate jump down;
    /// the regular demo, whose phase is entered, shows none.
    @Test func aFreshBetaBlockerShowsAsAJump() throws {
        let now = Fixtures.date("2026-11-28T12:30:00+01:00")
        let today = LocalDate(now, in: Fixtures.berlin)
        let fresh = DemoData(now: now, timeZone: Fixtures.berlin, betaBlockerDays: 4)
        var settings = fresh.settings
        settings.medication.phases = []
        let engine = MetricsEngine(settings: settings, timeZone: Fixtures.berlin)
        let jump = try #require(engine.restingHeartRateJump(nights: engine.resolvedNights(fresh.batch.nights), asOf: today))
        #expect(jump.delta < -5)

        let regular = pipeline.engine.restingHeartRateJump(nights: pipeline.engine.resolvedNights(pipeline.data.batch.nights), asOf: pipeline.today)
        #expect(regular == nil)
    }

    @Test func todayHasEverythingHeuteShows() throws {
        let dashboard = pipeline.dashboard

        let score = try #require(dashboard.recovery.score)
        #expect((40...95).contains(score.value))
        #expect((28...77).contains(try #require(dashboard.exertion).exertion))
        #expect(!dashboard.workouts.isEmpty)
        #expect(dashboard.load?.acwrBand != nil)
        #expect(!dashboard.hrvStatusHistory.isEmpty)
        #expect(dashboard.recentNights.allSatisfy { $0.recovery.score != nil })
        #expect(dashboard.recentNights.contains { $0.recovery.score?.zone != .green })
        #expect(dashboard.phase?.isBetaBlocker == true)

        let sleep = try #require(dashboard.sleep)
        #expect(sleep.bedtime != nil)
        #expect(sleep.nadir != nil)
        #expect(sleep.regularity != nil)
        #expect(sleep.debtHours > 0)
        #expect(sleep.heartRate.count > 20)
        #expect(score.vitals.readings.count == NightVital.allCases.count)
    }

    @Test func aWorkoutComesFromTwoSourcesAndANapCounts() {
        let clusters = pipeline.engine.clusters(pipeline.data.batch.workouts, overrides: [])

        #expect(clusters.contains { $0.members.count == 2 })
        #expect(pipeline.data.batch.nights.contains { $0.isNap })
    }

    @Test func journalShowsClearUncertainAndPendingTags() throws {
        let insights = pipeline.insights
        let recovery = try #require(insights.impacts[.recovery])

        #expect(insights.impact(.manual("alkohol"), .recovery)?.status == .clear)
        #expect((insights.impact(.manual("alkohol"), .recovery)?.difference ?? 0) < 0)
        #expect(recovery.contains { $0.status == .uncertain })
        #expect(recovery.contains { $0.status == .tooFew && $0.withCount > 0 })
        #expect(recovery.contains { $0.tag.isAuto && $0.status != .tooFew })
        #expect(insights.autoTags[pipeline.today.adding(days: -1)]?.isEmpty == false)
        #expect(pipeline.data.journal.entry(on: pipeline.today.adding(days: -1)) == nil)
    }

    @Test func trendsCoverAYearWithAndWithoutMedication() {
        let batch = pipeline.data.batch
        let engine = pipeline.engine
        let trends = TrendCalculator(schedule: engine.schedule).summary(nights: engine.resolvedNights(batch.nights), vitals: batch.vitals, today: pipeline.today)

        #expect(trends.restingHeartRateByMonth.count >= 12)
        #expect(trends.comparison.count == 2)
        #expect(trends.latestVO2Max != nil)
        #expect(trends.recent[.walkingHeartRate] != nil)
        #expect(trends.recent[.heartRateRecovery] != nil)
    }

    @Test func nothingLiesInTheFuture() {
        let now = pipeline.data.now
        let batch = pipeline.data.batch

        #expect(batch.heartRates.allSatisfy { $0.timestamp <= now })
        #expect(batch.workouts.allSatisfy { $0.end <= now })
        #expect(batch.nights.allSatisfy { $0.sleepEnd <= now })
        #expect(batch.vitals.allSatisfy { $0.date <= now })
        #expect(batch.mindful.allSatisfy { $0.end <= now })
    }

    @Test func theSameMomentGivesTheSameData() {
        let again = DemoData(now: pipeline.data.now, timeZone: Fixtures.berlin)

        #expect(again.batch == pipeline.data.batch)
        #expect(again.journal == pipeline.data.journal)
        #expect(again.settings == pipeline.data.settings)
    }

    @Test func anEarlyMorningStillHasLastNightsRecovery() {
        let early = DemoPipeline(now: Fixtures.date("2026-11-28T09:00:00+01:00"))

        #expect(early.dashboard.recovery.score != nil)
    }

    @Test(arguments: 0..<7) func everyWeekdayHasAFilledHeuteAtMidday(daysAhead: Int) {
        let midday = Fixtures.date("2026-11-29T12:30:00+01:00").addingTimeInterval(Double(daysAhead) * 86_400)
        let dashboard = DemoPipeline(now: midday).dashboard

        #expect(dashboard.recovery.score != nil)
        #expect(dashboard.sleep?.bedtime != nil)
        #expect(!dashboard.workouts.isEmpty)
        #expect((dashboard.exertion?.exertion ?? 0) > 4)
    }

    @Test func theImporterDeliversTheDataOnce() async throws {
        let importer = DemoImporter(data: pipeline.data)

        let first = try await importer.importChanges(since: nil)
        let second = try await importer.importChanges(since: first.anchor)

        #expect(first.batch == pipeline.data.batch)
        #expect(second.batch.recordCount == 0)
        #expect(second.anchor == first.anchor)
    }
}
