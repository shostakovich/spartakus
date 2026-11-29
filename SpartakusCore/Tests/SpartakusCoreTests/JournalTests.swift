import Foundation
import Testing
@testable import SpartakusCore

@Suite("Journal, auto tags and impact")
struct JournalTests {
    let utc = Fixtures.utc
    let day = LocalDate(year: 2026, month: 11, day: 26)
    let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    func d(_ offset: Int) -> LocalDate { day.adding(days: offset) }

    // MARK: Model and merge

    @Test func mergeKeepsTheNewerEntryPerDayAndIsCommutative() {
        let phone = Journal(entries: [
            JournalEntry(day: d(-1), tags: ["alkohol"], confirmed: true, modifiedAt: t0.addingTimeInterval(60)),
            JournalEntry(day: d(-2), tags: ["sauna"], confirmed: true, modifiedAt: t0),
        ], customTags: [JournalTag(id: "katze", name: "Katze", isCustom: true, createdAt: t0, modifiedAt: t0)])
        let mac = Journal(entries: [
            JournalEntry(day: d(-1), tags: [], confirmed: true, modifiedAt: t0),
            JournalEntry(day: d(-2), tags: ["sauna", "reise"], confirmed: true, modifiedAt: t0.addingTimeInterval(5)),
            JournalEntry(day: d(-3), rejectedAutoTags: [.highExertion], modifiedAt: t0),
        ], customTags: [JournalTag(id: "katze", name: "Katze im Schlafzimmer", isCustom: true, createdAt: t0, modifiedAt: t0.addingTimeInterval(9))])

        let merged = Journal.merge(phone, mac)

        #expect(merged == Journal.merge(mac, phone))
        #expect(Journal.merge(merged, merged) == merged)
        #expect(merged.entry(on: d(-1))?.tags == ["alkohol"])
        #expect(merged.entry(on: d(-2))?.tags == ["sauna", "reise"])
        #expect(merged.entry(on: d(-3))?.rejectedAutoTags == [.highExertion])
        #expect(merged.tag(id: "katze")?.name == "Katze im Schlafzimmer")
        #expect(merged.confirmedDays == 2)
    }

    @Test func journalRoundTripsAndDropsUnknownAutoTags() throws {
        let journal = Journal(entries: [JournalEntry(day: day, tags: ["stress"], confirmed: true, rejectedAutoTags: [.yoga], modifiedAt: t0)])
        let data = try JSONEncoder().encode(journal)
        #expect(try JSONDecoder().decode(Journal.self, from: data) == journal)

        let future = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"yoga\"", with: "\"yoga\",\"sunlight\"")
        let decoded = try JSONDecoder().decode(Journal.self, from: Data(future.utf8))
        #expect(decoded.entry(on: day)?.rejectedAutoTags == [.yoga])
    }

    @Test func catalogHasTheDefaultsAndFrequentTagsFollowUsage() {
        var journal = Journal()
        #expect(journal.catalog.map(\.name).prefix(5) == ["Alkohol", "Spätes Essen", "Bildschirm im Bett", "Stress", "Magnesium"])
        #expect(journal.catalog.count == 14)
        #expect(journal.frequentTags().map(\.id) == ["alkohol", "spaetes-essen", "bildschirm-im-bett", "stress", "magnesium"])

        let custom = JournalTag.custom(name: "Katze im Schlafzimmer", now: t0)
        journal.set(custom)
        for offset in 1...3 { journal.set(JournalEntry(day: d(-offset), tags: ["sauna", custom.id], confirmed: true, modifiedAt: t0)) }
        #expect(journal.catalog.last?.id == custom.id)
        #expect(journal.frequentTags(count: 2).map(\.id).sorted() == ["sauna", custom.id].sorted())
    }

    // MARK: Auto tags

    func workout(_ category: ActivityCategory, _ start: String, minutes: Double) -> WorkoutFact {
        let date = Fixtures.date(start)
        return WorkoutFact(category: category, start: date, end: date.addingTimeInterval(minutes * 60))
    }

    @Test func autoTagsFollowTheirThresholds() {
        let tagger = AutoTagger()
        let sleep = Fixtures.date("2026-11-25T23:40:00Z")
        let run = workout(.running, "2026-11-25T20:00:00Z", minutes: 100)   // ends 21:40, 2 h before sleep
        let facts = DayFacts(day: d(-1), exertion: 65, workouts: [run, workout(.strength, "2026-11-25T07:10:00Z", minutes: 35)],
                             mindfulMinutes: 12, nextSleepStart: sleep, bedtimeDeltaMinutes: 50)

        let tags = Set(tagger.matches(facts).map(\.tag))

        #expect(tags == [.highExertion, .lateWorkout, .strength, .longWorkout, .lateBedtime, .meditation])
        let late = tagger.matches(facts).first { $0.tag == .lateWorkout }
        #expect(late?.evidence == .lateWorkout(category: .running, end: run.end, hoursBeforeSleep: 2))

        let quiet = DayFacts(day: d(-2), exertion: 29.9, workouts: [], mindfulMinutes: 0, nextSleepStart: sleep, bedtimeDeltaMinutes: 44)
        #expect(tagger.matches(quiet).map(\.tag) == [.restDay])
        let yoga = DayFacts(day: d(-3), exertion: 64.9, workouts: [workout(.mobility, "2026-11-23T18:00:00Z", minutes: 89)])
        #expect(tagger.matches(yoga).map(\.tag) == [.yoga])
    }

    @Test func theHighExertionTagKeepsItsStoredName() {
        #expect(AutoTag(rawValue: "highStrain") == .highExertion)
    }

    @Test func daysWithoutTheDataCantBeJudged() {
        let tagger = AutoTagger()
        let old = DayFacts(day: d(-400), exertion: nil, nextSleepStart: Date(), bedtimeDeltaMinutes: 10)
        #expect(!tagger.isJudgeable(.highExertion, old))
        #expect(!tagger.isJudgeable(.meditation, old))
        #expect(tagger.isJudgeable(.lateBedtime, old))
        #expect(!tagger.isJudgeable(.lateWorkout, DayFacts(day: day, exertion: 3)))
    }

    @Test func aDayWithoutADayExertionGetsNoWorkoutTags() {
        let sleep = Fixtures.date("2016-05-01T23:00:00Z")
        let old = DayFacts(day: LocalDate(year: 2016, month: 5, day: 1), exertion: nil,
                           workouts: [workout(.strength, "2016-05-01T07:00:00Z", minutes: 40),
                                      workout(.mobility, "2016-05-01T12:00:00Z", minutes: 30),
                                      workout(.running, "2016-05-01T20:00:00Z", minutes: 120)],
                           nextSleepStart: sleep)

        #expect(AutoTagger().matches(old).isEmpty)
    }

    // MARK: Statistics

    @Test func tQuantileMatchesTables() {
        #expect(abs(ImpactAnalyzer.tQuantile(0.975, degreesOfFreedom: 4) - 2.776) < 0.02)
        #expect(abs(ImpactAnalyzer.tQuantile(0.975, degreesOfFreedom: 10) - 2.228) < 0.005)
        #expect(abs(ImpactAnalyzer.tQuantile(0.975, degreesOfFreedom: 30) - 2.042) < 0.002)
        #expect(abs(ImpactAnalyzer.tQuantile(0.975, degreesOfFreedom: 10_000) - 1.960) < 0.001)
    }

    func outcomes(_ values: [LocalDate: Double]) -> [LocalDate: DayOutcome] {
        values.mapValues { DayOutcome(day: .init(year: 2000, month: 1, day: 1), values: [.recovery: $0]) }
    }

    @Test func welchIntervalAndGroups() throws {
        let with = [50.0, 52, 48, 51, 49, 47]
        let without = [61.0, 63, 59, 60, 62, 58, 61, 64]
        var values: [LocalDate: Double] = [:]
        for (index, value) in with.enumerated() { values[d(-index)] = value }
        for (index, value) in without.enumerated() { values[d(-20 - index)] = value }
        let sample = TagSample(eligible: Set(values.keys), tagged: Set((0..<with.count).map { d(-$0) }))

        let impact = ImpactAnalyzer().impact(of: .manual("alkohol"), sample: sample, outcomes: outcomes(values), metric: .recovery)

        #expect(impact.withCount == 6 && impact.withoutCount == 8)
        let difference = try #require(impact.difference)
        #expect(abs(difference - (49.5 - 61)) < 1e-9)
        // Welch by hand: s² = 3.5 and 4.0, df ≈ 11.4, t ≈ 2.19.
        let se = (3.5 / 6 + 4.0 / 8).squareRoot()
        let interval = try #require(impact.interval)
        #expect(abs((interval.upperBound - interval.lowerBound) / 2 / se - 2.19) < 0.02)
        #expect(impact.status == .clear)

        let noisy = values.mapValues { $0 + ($0 < 55 ? 11 : 0) }
        #expect(ImpactAnalyzer().impact(of: .manual("x"), sample: sample, outcomes: outcomes(noisy), metric: .recovery).status == .uncertain)
        let few = TagSample(eligible: sample.eligible, tagged: [d(0), d(-1), d(-2), d(-3)])
        let tooFew = ImpactAnalyzer().impact(of: .manual("x"), sample: few, outcomes: outcomes(values), metric: .recovery)
        #expect(tooFew.status == .tooFew)
        #expect(tooFew.missingDays(minimum: 5) == 1)
        #expect(tooFew.interval == nil)
    }

    // MARK: End to end

    /// 60 nights; after every day tagged `alkohol` (saved in the journal) the next night has lower HRV and a
    /// higher resting HR, so recovery the morning after is lower.
    @Test func tagOnADayIsComparedWithTheNightEndingTheNextDay() throws {
        let tagged = Set(stride(from: -40, through: -2, by: 4).map { d($0) })
        let nights = (-60 ... 0).map { offset -> NightlyRecovery in
            let bad = tagged.contains(d(offset - 1))
            return Fixtures.night(.ouraAPI, d(offset).description, hrv: bad ? 38 : 50 + Double(abs(offset) % 5),
                                  lowestHR: bad ? 56 : 50 + Double(abs(offset) % 3))
        }
        var journal = Journal()
        for offset in -45 ... -1 {
            journal.set(JournalEntry(day: d(offset), tags: tagged.contains(d(offset)) ? ["alkohol"] : [], confirmed: offset > -42, modifiedAt: t0))
        }
        let custom = JournalTag.custom(name: "Neu", now: t0.addingTimeInterval(10))
        journal.set(custom)
        journal.set(JournalEntry(day: d(-1), tags: [custom.id], confirmed: true, modifiedAt: t0.addingTimeInterval(20)))
        let engine = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.berlin)
        let input = JournalHistoryInput(nights: nights, loads: (-60 ... 0).map { DailyLoad(day: d($0), trimp: 40) }, workouts: [],
                                        mindful: [], nadirs: [:], journal: journal)

        let insights = engine.journalInsights(input)

        let alcohol = try #require(insights.impact(.manual("alkohol"), .recovery))
        #expect(alcohol.status == .clear)
        #expect(alcohol.difference! < -10)
        // Only saved days count (−41 … −1): the ten tagged days −40, −36, … −4.
        #expect(alcohol.withCount == 10)
        #expect(alcohol.withoutCount == 31)
        #expect(insights.impact(.manual("alkohol"), .hrv)!.difference! < 0)
        #expect(insights.impact(.manual("alkohol"), .restingHeartRate)!.difference! > 0)
        // The custom tag only counts on the day saved after it was created.
        #expect(insights.samples[.manual(custom.id)]?.eligible == [d(-1)])
        #expect(insights.journalDays == 41)
        // Auto tags: low exertion without workouts is a rest day everywhere, and judgeable everywhere.
        #expect(insights.samples[.auto(.restDay)]?.tagged.count == 61)
        #expect(insights.activeAutoTags(on: d(-1), journal: journal).contains { $0.tag == .restDay })
    }

    @Test func turnedOffAutoTagsCountAsWithout() {
        var journal = Journal()
        journal.set(JournalEntry(day: d(-1), rejectedAutoTags: [.restDay], modifiedAt: t0))
        let nights = (-3 ... 0).map { Fixtures.night(.ouraAPI, d($0).description) }
        let insights = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.berlin).journalInsights(
            JournalHistoryInput(nights: nights, loads: (-3 ... 0).map { DailyLoad(day: d($0), trimp: 10) }, workouts: [], mindful: [],
                                nadirs: [:], journal: journal))

        #expect(insights.samples[.auto(.restDay)]?.eligible.contains(d(-1)) == true)
        #expect(insights.samples[.auto(.restDay)]?.tagged.contains(d(-1)) == false)
        #expect(insights.activeAutoTags(on: d(-1), journal: journal).isEmpty)
        #expect(insights.autoTags[d(-1)]?.contains { $0.tag == .restDay } == true)
    }

    @Test func meditationNeedsMindfulDataAndLateBedtimeTheUsualTime() {
        let nights = (-20 ... 0).map { offset in
            Fixtures.night(.ouraAPI, d(offset).description, sleepHours: offset == 0 ? 7 : 8)   // last night starts 1 h later
        }
        let session = MindfulSession(ref: SourceRef(source: .otherHealthKit, recordID: "m1"), start: d(-5).startDate(in: Fixtures.berlin),
                                     end: d(-5).startDate(in: Fixtures.berlin).addingTimeInterval(720), day: d(-5))
        let insights = MetricsEngine(settings: MetricsSettings(), timeZone: Fixtures.berlin).journalInsights(
            JournalHistoryInput(nights: nights, loads: [], workouts: [], mindful: [session], nadirs: [:], journal: Journal()))

        #expect(insights.samples[.auto(.meditation)]?.tagged == [d(-5)])
        #expect(insights.samples[.auto(.meditation)]?.eligible.min() == d(-5))
        #expect(insights.samples[.auto(.lateBedtime)]?.tagged == [d(-1)])
        #expect(insights.facts[d(-1)]?.bedtimeDeltaMinutes == 60)
        #expect(insights.samples[.auto(.highExertion)]?.eligible.isEmpty == true)
    }

    @Test func mindfulSessionsTravelInDayPackagesWithoutChangingOldOnes() throws {
        let empty = DayPackage(day: day, timeZone: utc, workouts: [], nights: [Fixtures.night(.ouraAPI, day.description)], activities: [], heartRates: [])
        let json = String(decoding: try JSONEncoder().encode(empty), as: UTF8.self)
        #expect(!json.contains("mindful"))

        let start = day.startDate(in: utc).addingTimeInterval(8 * 3600)
        let session = MindfulSession(ref: SourceRef(source: .otherHealthKit, recordID: "m"), start: start, end: start.addingTimeInterval(600), day: day)
        let other = MindfulSession(ref: SourceRef(source: .otherHealthKit, recordID: "n"), start: start, end: start, day: d(1))
        let package = DayPackage(day: day, timeZone: utc, workouts: [], nights: [], activities: [], heartRates: [], mindful: [session, other])
        let decoded = try DayPackageCodec.decode(DayPackageCodec.encode(package))
        #expect(decoded.mindful == [session])
        #expect(session.minutes == 10)
        #expect(ImportBatch(mindful: [session]).vitalDays == [day])
    }
}
