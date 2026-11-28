import Foundation
import Testing
@testable import StrainCore

final class MockPackageStore: PackageStore, @unchecked Sendable {
    let uploads = Locked<[[EncodedPackage]]>([])
    let requestedTokens = Locked<[Data?]>([])
    var changes = PackageChanges(packages: [], token: nil)

    func upload(_ packages: [EncodedPackage]) async throws {
        uploads.withValue { $0.append(packages) }
    }

    func changes(since token: Data?) async throws -> PackageChanges {
        requestedTokens.withValue { $0.append(token) }
        return changes
    }
}

final class MockPackageSource: PackageSourceData, @unchecked Sendable {
    var records: [LocalDate: DayRecords] = [:]
    var range: ClosedRange<LocalDate>?
    let hashes = Locked<[LocalDate: String]>([:])

    func dayRecords(for day: LocalDate, timeZone: TimeZone) async throws -> DayRecords { records[day] ?? DayRecords() }
    func dataDays() async throws -> ClosedRange<LocalDate>? { range }
    func uploadedHashes() async throws -> [LocalDate: String] { hashes.current }
    func setUploadedHashes(_ new: [LocalDate: String]) async throws { hashes.withValue { $0.merge(new) { _, b in b } } }
}

@Suite("Day packages")
struct DayPackageTests {
    let day = LocalDate(year: 2026, month: 11, day: 25)

    @Test func selectsRecordsOfTheLocalDay() {
        let inDay = Fixtures.workout(.appleWatch, "w1", "running", "2026-11-25T07:00:00+01:00", "2026-11-25T08:00:00+01:00")
        let lateYesterday = Fixtures.workout(.appleWatch, "w0", "running", "2026-11-24T23:30:00+01:00", "2026-11-25T00:30:00+01:00")
        let night = Fixtures.night(.ouraAPI, "2026-11-25")
        let hr = [Fixtures.hr(.appleWatch, "a", "2026-11-25T00:10:00+01:00", 60), Fixtures.hr(.appleWatch, "b", "2026-11-24T23:59:00+01:00", 60)]

        let package = DayPackage(day: day, timeZone: Fixtures.berlin, workouts: [inDay, lateYesterday], nights: [night],
                                 activities: [], heartRates: hr)

        #expect(package.workouts.map(\.ref) == [inDay.ref])
        #expect(package.nights.count == 1)
        #expect(package.unpackedHeartRates.count == 1)
    }

    @Test func heartRateIsCondensedPerSourceAndMinute() {
        let hr = [
            Fixtures.hr(.appleWatch, "a", "2026-11-25T08:00:05Z", 100),
            Fixtures.hr(.appleWatch, "b", "2026-11-25T08:00:35Z", 103, .workout),
            Fixtures.hr(.ouraAPI, "c", "2026-11-25T08:00:10Z", 90),
            Fixtures.hr(.appleWatch, "d", "2026-11-25T08:01:00Z", 999),
        ]

        let samples = DayPackage(day: day, timeZone: Fixtures.utc, workouts: [], nights: [], activities: [], heartRates: hr).unpackedHeartRates

        #expect(samples.count == 2)
        let watch = samples.first { $0.source == .appleWatch }!
        #expect(watch.bpm == 101.5)
        #expect(watch.context == .workout)
        #expect(watch.timestamp == Fixtures.date("2026-11-25T08:00:00Z"))
    }

    @Test func condensingDoesNotChangeTheDeduplicatedHeartRate() {
        var raw: [HeartRateSample] = []
        for second in stride(from: 0, to: 3600, by: 7) {
            let time = Fixtures.date("2026-11-25T08:00:00Z").addingTimeInterval(Double(second))
            raw.append(HeartRateSample(ref: SourceRef(source: .garminViaHealthKit, recordID: "g\(second)"), timestamp: time, bpm: 120 + Double(second % 40)))
            if second % 300 == 0 {
                raw.append(HeartRateSample(ref: SourceRef(source: .ouraAPI, recordID: "o\(second)"), timestamp: time, bpm: 110))
            }
        }
        let windows = [WorkoutWindow(source: .garminViaHealthKit, interval: DateInterval(start: Fixtures.date("2026-11-25T08:10:00Z"), duration: 1800))]
        let dedup = HeartRateDeduplicator()

        let packed = DayPackage(day: day, timeZone: Fixtures.utc, workouts: [], nights: [], activities: [], heartRates: raw).unpackedHeartRates
        let before = dedup.deduplicate(raw, workoutWindows: windows)
        let after = dedup.deduplicate(packed, workoutWindows: windows)

        #expect(before.count == after.count)
        for (a, b) in zip(before, after) {
            #expect(a.start == b.start && a.source == b.source && a.isWorkout == b.isWorkout)
            #expect(abs(a.bpm - b.bpm) <= 0.05)
        }
    }

    @Test func codecRoundTripsAndHashesDeterministically() throws {
        let workouts = [
            Fixtures.workout(.appleWatch, "w1", "running", "2026-11-25T07:00:00Z", "2026-11-25T08:00:00Z"),
            Fixtures.workout(.ouraAPI, "o1", "running", "2026-11-25T07:01:00Z", "2026-11-25T08:00:00Z"),
        ]
        let hr = [Fixtures.hr(.appleWatch, "a", "2026-11-25T08:00:05Z", 100), Fixtures.hr(.ouraAPI, "c", "2026-11-25T08:00:10Z", 90)]
        let first = DayPackage(day: day, timeZone: Fixtures.utc, workouts: workouts, nights: [Fixtures.night(.ouraAPI, "2026-11-25")], activities: [], heartRates: hr)
        let shuffled = DayPackage(day: day, timeZone: Fixtures.utc, workouts: workouts.reversed(), nights: [Fixtures.night(.ouraAPI, "2026-11-25")], activities: [], heartRates: hr.reversed())

        let encoded = try DayPackageCodec.encode(first)

        #expect(try DayPackageCodec.decode(encoded) == first)
        #expect(try DayPackageCodec.encode(shuffled).hash == encoded.hash)
        #expect(encoded.payload.count < 2000)
    }

    @Test func packageOfADayWithoutNewDataKeepsItsHash() throws {
        var ride = Fixtures.workout(.garminViaHealthKit, "g1", "Radfahren", "2026-11-25T07:00:00Z", "2026-11-25T09:00:00Z")
        ride.energyKcal = 1200
        ride.distanceMeters = 61_500
        let package = DayPackage(
            day: day, timeZone: Fixtures.utc,
            workouts: [ride, Fixtures.workout(.ouraAPI, "o1", "cycling", "2026-11-25T07:05:00Z", "2026-11-25T09:00:00Z")],
            nights: [Fixtures.night(.ouraAPI, "2026-11-25")], activities: [],
            heartRates: [Fixtures.hr(.garminViaHealthKit, "a", "2026-11-25T08:00:05Z", 140, .workout)]
        )

        let encoded = try DayPackageCodec.encode(package)

        #expect(encoded.version == 1)
        #expect(encoded.hash == "8baaa7f3e9e4cefb", "hash of this package before workouts gained a sport and facts")
    }

    @Test func refusesPackagesFromANewerAppVersion() {
        let future = EncodedPackage(day: day, version: DayPackage.currentVersion + 1, hash: "x", payload: Data())

        #expect(throws: DayPackageCodec.Error.unsupportedVersion(DayPackage.currentVersion + 1)) {
            try DayPackageCodec.decode(future)
        }
    }
}

@Suite("Cloud importer")
struct CloudImporterTests {
    let day = LocalDate(year: 2026, month: 11, day: 25)

    @Test func importsPackagesAsBatchThatReplacesTheirDays() async throws {
        let workout = Fixtures.workout(.garminViaHealthKit, "g1", "cycling", "2026-11-25T15:21:00Z", "2026-11-25T16:05:00Z")
        let package = DayPackage(day: day, timeZone: Fixtures.utc, workouts: [workout], nights: [], activities: [],
                                 heartRates: [Fixtures.hr(.garminViaHealthKit, "h", "2026-11-25T15:30:00Z", 140)])
        let remote = MockPackageStore()
        remote.changes = PackageChanges(packages: [try DayPackageCodec.encode(package)], token: Data("t2".utf8))

        let result = try await CloudImporter(remote: remote).importChanges(since: SyncAnchor(tokens: ["cloudkit": Data("t1".utf8)]))

        #expect(remote.requestedTokens.current == [Data("t1".utf8)])
        #expect(result.anchor.tokens["cloudkit"] == Data("t2".utf8))
        #expect(result.batch.workouts == [workout])
        #expect(result.batch.heartRates.count == 1)
        #expect(result.batch.replacing.count == RecordKind.allCases.count)
        #expect(result.batch.replacing.allSatisfy { $0.interval == day.interval(in: Fixtures.utc) && $0.sources == Set(DataSource.allCases) })
    }

    @Test func newerPackageVersionFailsWithoutMovingTheToken() async {
        let remote = MockPackageStore()
        remote.changes = PackageChanges(packages: [EncodedPackage(day: day, version: 99, hash: "x", payload: Data())], token: Data("t2".utf8))

        await #expect(throws: DayPackageCodec.Error.self) {
            _ = try await CloudImporter(remote: remote).importChanges(since: nil)
        }
    }
}

@Suite("Package uploader")
struct PackageUploaderTests {
    let first = LocalDate(year: 2026, month: 11, day: 1)

    func source(days: Int) -> MockPackageSource {
        let source = MockPackageSource()
        source.range = first...first.adding(days: days - 1)
        for offset in 0..<days {
            let day = first.adding(days: offset)
            source.records[day] = DayRecords(heartRates: [
                HeartRateSample(ref: SourceRef(source: .appleWatch, recordID: "\(offset)"), timestamp: day.startDate(in: Fixtures.utc).addingTimeInterval(3600), bpm: 70),
            ])
        }
        return source
    }

    @Test func firstRunUploadsEveryDayInBatches() async throws {
        let local = source(days: 25)
        let remote = MockPackageStore()

        let uploaded = try await PackageUploader(local: local, remote: remote, timeZone: Fixtures.utc, batchSize: 10).upload(changedDays: [])

        #expect(uploaded.count == 25)
        #expect(remote.uploads.current.map(\.count) == [10, 10, 5])
        #expect(local.hashes.current.count == 25)
    }

    @Test func limitSpreadsTheUploadNewestFirst() async throws {
        let local = source(days: 25)
        let remote = MockPackageStore()
        let uploader = PackageUploader(local: local, remote: remote, timeZone: Fixtures.utc, batchSize: 10)

        let firstPart = try await uploader.upload(changedDays: [], limit: 10)
        #expect(!firstPart.isComplete)
        #expect(firstPart.uploaded.first == first.adding(days: 24))
        #expect(firstPart.uploaded.count == 10)

        var outcome = firstPart
        var calls = 1
        while !outcome.isComplete {
            outcome = try await uploader.upload(changedDays: outcome.remainingChanged, limit: 10)
            calls += 1
        }
        #expect(calls == 3)
        #expect(local.hashes.current.count == 25)
    }

    @Test func changedDaysNotReachedAreHandedBack() async throws {
        let local = source(days: 30)
        let remote = MockPackageStore()
        let uploader = PackageUploader(local: local, remote: remote, timeZone: Fixtures.utc)
        _ = try await uploader.upload(changedDays: [])
        let old = first.adding(days: 2)
        let recent = first.adding(days: 29)
        for day in [old, recent] {
            local.records[day] = DayRecords(heartRates: [
                HeartRateSample(ref: SourceRef(source: .appleWatch, recordID: "changed\(day)"), timestamp: day.startDate(in: Fixtures.utc).addingTimeInterval(7200), bpm: 90),
            ])
        }

        let outcome = try await uploader.upload(changedDays: [old, recent], limit: 1)
        #expect(outcome.uploaded == [recent])
        #expect(outcome.remainingChanged == [old])
        #expect(!outcome.isComplete)
        let next = try await uploader.upload(changedDays: outcome.remainingChanged, limit: 1)
        #expect(next.uploaded == [old])
        #expect(next.isComplete)
    }

    @Test func unchangedDaysAreSkippedAndChangedOnesUploaded() async throws {
        let local = source(days: 5)
        let remote = MockPackageStore()
        let uploader = PackageUploader(local: local, remote: remote, timeZone: Fixtures.utc)
        try await uploader.upload(changedDays: [])

        let unchanged = try await uploader.upload(changedDays: Set(LocalDate.range(first, through: first.adding(days: 4))))
        local.records[first.adding(days: 2)]?.heartRates[0].bpm = 75
        let changed = try await uploader.upload(changedDays: [first.adding(days: 2)])

        #expect(unchanged.isEmpty)
        #expect(changed == [first.adding(days: 2)])
    }

    @Test func forceUploadsEverythingAgain() async throws {
        let local = source(days: 3)
        let remote = MockPackageStore()
        let uploader = PackageUploader(local: local, remote: remote, timeZone: Fixtures.utc)
        try await uploader.upload(changedDays: [])

        #expect(try await uploader.upload(changedDays: [], force: true).count == 3)
    }
}

@Suite("Override log")
struct OverrideLogTests {
    @Test func mergesLogsOfTwoDevicesInTheSameOrder() {
        let a = SourceRef(source: .appleWatch, recordID: "a"), b = SourceRef(source: .ouraAPI, recordID: "b")
        let phone = [LoggedOverride(id: "1", createdAt: Fixtures.date("2026-11-25T10:00:00Z"), override: .merge([a, b]))]
        let mac = [
            LoggedOverride(id: "2", createdAt: Fixtures.date("2026-11-25T11:00:00Z"), override: .detach(member: b, from: [a])),
            phone[0],
        ]

        let merged = OverrideLog.merge(phone, mac)

        #expect(merged.map(\.id) == ["1", "2"])
        #expect(OverrideLog.merge(mac, phone) == merged)
    }
}
