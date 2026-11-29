import Foundation
import Testing
@testable import SpartakusCore

final class MockPackageStore: PackageStore, @unchecked Sendable {
    let uploads = Locked<[[EncodedPackage]]>([])
    let deletions = Locked<[LocalDate]>([])
    let trackUploads = Locked<[SourceRef]>([])
    let trackDeletions = Locked<[SourceRef]>([])
    let requestedTokens = Locked<[Data?]>([])
    /// Pages handed out in turn; the last one repeats.
    var pages: [PackageChanges] = [PackageChanges(packages: [], token: nil)]
    var changes: PackageChanges {
        get { pages[0] }
        set { pages = [newValue] }
    }

    func upload(_ packages: [EncodedPackage]) async throws {
        uploads.withValue { $0.append(packages) }
    }

    func delete(days: [LocalDate]) async throws {
        deletions.withValue { $0 += days }
    }

    func upload(tracks: [WorkoutTrack]) async throws {
        trackUploads.withValue { $0 += tracks.map(\.workout) }
    }

    func delete(tracks: [SourceRef]) async throws {
        trackDeletions.withValue { $0 += tracks }
    }

    func changes(since token: Data?) async throws -> PackageChanges {
        let index = requestedTokens.withValue { requested in
            requested.append(token)
            return requested.count - 1
        }
        return pages[min(index, pages.count - 1)]
    }
}

final class MockPackageSource: PackageSourceData, @unchecked Sendable {
    var records: [LocalDate: DayRecords] = [:]
    var range: ClosedRange<LocalDate>?
    let hashes = Locked<[LocalDate: String]>([:])
    var tracks: [WorkoutTrack] = []
    let uploadedTracks = Locked<Set<SourceRef>>([])

    func pendingTracks(limit: Int) async throws -> [WorkoutTrack] {
        Array(tracks.filter { !uploadedTracks.current.contains($0.workout) }.prefix(limit))
    }

    func markTracksUploaded(_ workouts: [SourceRef]) async throws { uploadedTracks.withValue { $0.formUnion(workouts) } }

    let goneTracks = Locked<[SourceRef]>([])
    func deletedTracks(limit: Int) async throws -> [SourceRef] { Array(goneTracks.current.prefix(limit)) }
    func markTracksDeleted(_ workouts: [SourceRef]) async throws { goneTracks.withValue { $0.removeAll(where: workouts.contains) } }

    func dayRecords(for day: LocalDate, timeZone: TimeZone) async throws -> DayRecords { records[day] ?? DayRecords() }
    func dataDays() async throws -> ClosedRange<LocalDate>? { range }
    func uploadedHashes() async throws -> [LocalDate: String] { hashes.current }
    func setUploadedHashes(_ new: [LocalDate: String]) async throws { hashes.withValue { $0.merge(new) { _, b in b } } }
}

@Suite("Day packages")
struct DayPackageTests {
    let day = LocalDate(year: 2026, month: 11, day: 25)

    @Test func selectsRecordsOfTheLocalDay() throws {
        let inDay = Fixtures.workout(.appleWatch, "w1", "running", "2026-11-25T07:00:00+01:00", "2026-11-25T08:00:00+01:00")
        let lateYesterday = Fixtures.workout(.appleWatch, "w0", "running", "2026-11-24T23:30:00+01:00", "2026-11-25T00:30:00+01:00")
        let night = Fixtures.night(.ouraAPI, "2026-11-25")
        let hr = [Fixtures.hr(.appleWatch, "a", "2026-11-25T00:10:00+01:00", 60), Fixtures.hr(.appleWatch, "b", "2026-11-24T23:59:00+01:00", 60)]

        let package = DayPackage(day: day, timeZone: Fixtures.berlin, workouts: [inDay, lateYesterday], nights: [night],
                                 activities: [], heartRates: hr)

        #expect(package.workouts.map(\.ref) == [inDay.ref])
        #expect(package.nights.count == 1)
        #expect(try package.unpackedHeartRates.count == 1)
    }

    @Test func everySampleOfTheDayTravelsAtItsOwnTime() throws {
        let hr = [
            HeartRateSample(seriesSource: .appleWatch, bundleID: "w", timestamp: Fixtures.date("2026-11-25T08:00:05Z"), bpm: 100, context: .allDay),
            HeartRateSample(seriesSource: .appleWatch, bundleID: "w", timestamp: Fixtures.date("2026-11-25T08:00:35Z").addingTimeInterval(0.25), bpm: 103.4, context: .workout),
            HeartRateSample(seriesSource: .ouraAPI, bundleID: nil, timestamp: Fixtures.date("2026-11-25T08:00:10Z"), bpm: 90, context: .rest),
            HeartRateSample(seriesSource: .appleWatch, bundleID: "w", timestamp: Fixtures.date("2026-11-25T08:01:00Z"), bpm: 999, context: .allDay),
        ]

        let package = DayPackage(day: day, timeZone: Fixtures.utc, workouts: [], nights: [], activities: [], heartRates: hr)

        // The implausible 999 stays out.
        #expect(Set(try package.unpackedHeartRates) == Set(hr.prefix(3)))
    }

    @Test func aFullDayOfSamplesStaysSmall() throws {
        let samples = stride(from: 0.0, to: 86_400, by: 5).map {
            HeartRateSample(seriesSource: .appleWatch, bundleID: "w", timestamp: day.startDate(in: Fixtures.utc).addingTimeInterval($0),
                            bpm: 60 + Double(Int($0) % 37), context: .allDay)
        }
        let encoded = try DayPackageCodec.encode(DayPackage(day: day, timeZone: Fixtures.utc, workouts: [], nights: [], activities: [], heartRates: samples))

        #expect(try DayPackageCodec.decode(encoded).unpackedHeartRates == samples)
        // 17,280 samples: well within a CloudKit asset, a few hundred kilobytes at most.
        #expect(encoded.payload.count < 300_000)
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

        #expect(encoded.version == 2)
        #expect(encoded.hash == "e2db339cd9d14b48", "hash of this package in version 2")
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

        let result = try await CloudImporter(remote: remote).importChanges(since: SyncAnchor(tokens: ["cloudkit2": Data("t1".utf8)]))

        #expect(remote.requestedTokens.current == [Data("t1".utf8)])
        #expect(result.anchor.tokens["cloudkit2"] == Data("t2".utf8))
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

@Suite("Day packages version 2")
struct DayPackageVersionTwoTests {
    let day = LocalDate(year: 2026, month: 11, day: 25)

    @Test func aDayThatLostItsDataLosesItsPackageAndEmptyDaysGetNone() async throws {
        let local = MockPackageSource()
        local.range = day.adding(days: -2)...day
        local.records[day] = DayRecords(heartRates: [HeartRateSample(seriesSource: .appleWatch, bundleID: nil,
                                                                     timestamp: day.startDate(in: Fixtures.utc).addingTimeInterval(3600), bpm: 70, context: .allDay)])
        let remote = MockPackageStore()
        let uploader = PackageUploader(local: local, remote: remote, timeZone: Fixtures.utc)

        let first = try await uploader.upload(changedDays: [])
        #expect(first == [day])
        #expect(local.hashes.current[day.adding(days: -1)] == PackageUploader.emptyHash)

        local.records[day] = nil
        let second = try await uploader.upload(changedDays: [day])
        #expect(second.isEmpty)
        #expect(remote.deletions.current == [day])
        #expect(local.hashes.current[day] == PackageUploader.emptyHash)
        // Nothing to do on the next pass: empty days are known.
        _ = try await uploader.upload(changedDays: [])
        #expect(remote.deletions.current == [day])
    }

    @Test func aReceiverEmptiesADeletedDayInTheTimeZoneItCameIn() async throws {
        let package = DayPackage(day: day, timeZone: Fixtures.berlin, workouts: [], nights: [Fixtures.night(.ouraAPI, "2026-11-25")], activities: [], heartRates: [])
        let remote = MockPackageStore()
        remote.pages = [PackageChanges(packages: [try DayPackageCodec.encode(package)], token: Data("t1".utf8)),
                        PackageChanges(packages: [], deletedDays: [day], token: Data("t2".utf8))]
        let importer = CloudImporter(remote: remote)

        let first = try await importer.importChanges(since: nil)
        let second = try await importer.importChanges(since: first.anchor)

        #expect(second.batch.replacing.count == RecordKind.allCases.count)
        #expect(second.batch.replacing.allSatisfy { $0.interval == day.interval(in: Fixtures.berlin) })
        #expect(second.anchor.tokens["cloudkit2"] == Data("t2".utf8))
    }

    @Test func aDeletedDayNeverReceivedEmptiesNothing() async throws {
        let remote = MockPackageStore()
        remote.pages = [PackageChanges(packages: [], deletedDays: [day], token: Data("t1".utf8))]

        let result = try await CloudImporter(remote: remote).importChanges(since: nil)

        #expect(result.batch.replacing.isEmpty)
    }

    @Test func daysBeforeTheDataLeftLoseTheirPackage() async throws {
        let local = MockPackageSource()
        local.range = day...day
        local.records[day] = DayRecords(nights: [Fixtures.night(.ouraAPI, day.description)])
        local.hashes.withValue { $0 = [day.adding(days: -30): "old", day.adding(days: -31): PackageUploader.emptyHash] }
        let remote = MockPackageStore()

        _ = try await PackageUploader(local: local, remote: remote, timeZone: Fixtures.utc).upload(changedDays: [day.adding(days: -40)])

        #expect(remote.deletions.current == [day.adding(days: -30)])
        #expect(local.hashes.current[day.adding(days: -30)] == PackageUploader.emptyHash)
    }

    @Test func whenNoDataIsLeftEveryPackageGoes() async throws {
        let local = MockPackageSource()
        local.range = nil
        local.hashes.withValue { $0 = [day: "old"] }
        let remote = MockPackageStore()

        _ = try await PackageUploader(local: local, remote: remote, timeZone: Fixtures.utc).upload(changedDays: [])

        #expect(remote.deletions.current == [day])
    }

    @Test func pagesAreStoredOneAtATimeWithTheirToken() async throws {
        let pages = (0..<3).map { offset in
            let package = DayPackage(day: day.adding(days: -offset), timeZone: Fixtures.utc, workouts: [],
                                     nights: [Fixtures.night(.ouraAPI, day.adding(days: -offset).description)], activities: [], heartRates: [])
            return PackageChanges(packages: [try! DayPackageCodec.encode(package)], token: Data("t\(offset)".utf8), moreComing: offset < 2)
        }
        let remote = MockPackageStore()
        remote.pages = pages
        let store = MockStore()

        let report = await SyncCoordinator(importers: [CloudImporter(remote: remote)], store: store, timeZone: Fixtures.utc).sync()

        #expect(report.failures.isEmpty)
        #expect(store.applied.current.count == 3)
        #expect(store.applied.current.map { $0.1.nights.count } == [1, 1, 1])
        #expect(store.anchors.current["icloud"]?.tokens["cloudkit2"] == Data("t2".utf8))
    }

    @Test func tracksGoUpOnce() async throws {
        let local = MockPackageSource()
        local.tracks = (0..<3).map { index in
            WorkoutTrack(workout: SourceRef(source: .appleWatch, recordID: "w\(index)"),
                         points: [WorkoutTrack.Point(time: Fixtures.date("2026-11-25T08:00:00Z"), latitude: 1, longitude: 2)])
        }
        let remote = MockPackageStore()
        let uploader = PackageUploader(local: local, remote: remote, timeZone: Fixtures.utc)

        #expect(try await uploader.uploadTracks(limit: 2) == 2)
        #expect(try await uploader.uploadTracks(limit: 2) == 1)
        #expect(try await uploader.uploadTracks(limit: 2) == 0)
        #expect(Set(remote.trackUploads.current) == Set(local.tracks.map(\.workout)))
    }

    @Test func tracksOfRecordingsThatWentAwayAreRemovedOnce() async throws {
        let local = MockPackageSource()
        let gone = SourceRef(source: .appleWatch, recordID: "gone")
        local.goneTracks.withValue { $0 = [gone] }
        let remote = MockPackageStore()
        let uploader = PackageUploader(local: local, remote: remote, timeZone: Fixtures.utc)

        _ = try await uploader.uploadTracks(limit: 2)
        _ = try await uploader.uploadTracks(limit: 2)

        #expect(remote.trackDeletions.current == [gone])
    }
}
