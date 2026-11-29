import Foundation
import Testing
@testable import SpartakusCore

@Suite("Heart rate series")
struct HeartRateSeriesTests {
    let start = Fixtures.date("2026-11-20T08:00:00Z")

    private func sample(_ second: Double, _ bpm: Double, _ context: HeartRateContext = .workout, bundle: String? = "com.apple.health") -> HeartRateSample {
        HeartRateSample(seriesSource: .appleWatch, bundleID: bundle, timestamp: start.addingTimeInterval(second), bpm: bpm, context: context)
    }

    @Test func aSampleReadBackEqualsTheOneThatWentIn() throws {
        let samples = [sample(0.0004, 72.04, .allDay), sample(5.1234, 151.36), sample(9.9, 199.95, .rest)]
        let key = HeartRateSeriesKey(samples[0])
        let series = HeartRateSeries(key: key, points: HeartRateSeries.grouped(samples)[key]!)

        let decoded = try HeartRateSeries(key: key, encoded: series.encoded())

        #expect(decoded == series)
        #expect(decoded.samples == samples)
        #expect(samples.map(\.bpm) == [72.0, 151.4, 200.0])
    }

    @Test func encodingIsDeterministicAndCompact() throws {
        let day = (0..<17_280).map { sample(Double($0) * 5, 60 + Double($0 % 40)) }
        let key = HeartRateSeriesKey(day[0])
        let series = HeartRateSeries(key: key, points: HeartRateSeries.grouped(day)[key]!)

        let data = try series.encoded()

        #expect(try series.encoded() == data)
        // A whole day at five seconds: a few kilobytes instead of 17,280 rows.
        #expect(data.count < 20_000)
    }

    @Test func mergingReplacesAPointAtTheSameTime() {
        let key = HeartRateSeriesKey(sample(0, 60))
        var series = HeartRateSeries(key: key, points: [sample(0, 60), sample(5, 61)].map(HeartRateSeries.Point.init))

        series.merge([sample(5, 99), sample(10, 62)].map(HeartRateSeries.Point.init))

        #expect(series.samples.map(\.bpm) == [60, 99, 62])
    }

    @Test func removingKeepsTheGivenTimesAndReportsTheRest() {
        let key = HeartRateSeriesKey(sample(0, 60))
        var series = HeartRateSeries(key: key, points: (0..<6).map { sample(Double($0) * 5, 60) }.map(HeartRateSeries.Point.init))
        let keep = HeartRateSeries.Point(sample(10, 60)).milliseconds

        let removed = series.remove(in: DateInterval(start: start.addingTimeInterval(5), end: start.addingTimeInterval(20)), keeping: [keep])

        #expect(removed.count == 2)
        #expect(series.points.count == 4)
        #expect(series.firstAllDay == nil)
    }

    @Test func samplesGroupByUTCDaySourceAndApp() {
        let lateEvening = HeartRateSample(seriesSource: .appleWatch, bundleID: "a", timestamp: Fixtures.date("2026-11-20T23:59:59Z"), bpm: 60, context: .allDay)
        let afterMidnight = HeartRateSample(seriesSource: .appleWatch, bundleID: "a", timestamp: Fixtures.date("2026-11-21T00:00:01Z"), bpm: 60, context: .allDay)
        let otherApp = HeartRateSample(seriesSource: .appleWatch, bundleID: "b", timestamp: Fixtures.date("2026-11-20T23:59:58Z"), bpm: 60, context: .allDay)

        #expect(HeartRateSeries.grouped([lateEvening, afterMidnight, otherApp]).count == 3)
    }

    @Test func corruptBytesThrowInsteadOfTrapping() throws {
        let key = HeartRateSeriesKey(day: LocalDate(year: 2026, month: 1, day: 1), source: .appleWatch, bundleID: nil)
        // A huge count, then a time delta that overflows Int64 on the second point.
        var bytes: [UInt8] = [1]
        VarintCodec.append(UInt64.max, to: &bytes)
        for _ in 0..<2 {
            VarintCodec.append(VarintCodec.zigzag(.max), to: &bytes)
            VarintCodec.append(0, to: &bytes)
            bytes.append(0)
        }
        let compressed = try (Data(bytes) as NSData).compressed(using: .zlib) as Data
        #expect(throws: (any Error).self) { try HeartRateSeries(key: key, encoded: compressed) }
        #expect(throws: (any Error).self) { try WorkoutTrack(workout: SourceRef(source: .appleWatch, recordID: "w"), encoded: compressed) }
        let packed = PackedSeries(source: .appleWatch, bundleID: nil, start: .max, deltas: [1], tenths: [600], contexts: [0])
        #expect(throws: (any Error).self) { try packed.unpacked() }
    }

    @Test func refusesANewerFormat() throws {
        let compressed = try (Data([9, 0]) as NSData).compressed(using: .zlib) as Data
        #expect(throws: HeartRateSeries.CodecError.unsupportedVersion(9)) {
            try HeartRateSeries(key: HeartRateSeriesKey(day: LocalDate(year: 2026, month: 1, day: 1), source: .appleWatch, bundleID: nil), encoded: compressed)
        }
    }
}
