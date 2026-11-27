import Foundation

public struct ResolvedNight: Hashable, Sendable {
    public var recovery: NightlyRecovery
    public var sources: [SourceRef]

    public var night: LocalDate { recovery.night }
}

/// One record per night: the highest-priority source wins, missing fields are filled from lower-priority ones.
/// Naps are not nights; `naps(_:nights:timeZone:)` hands them to the sleep need.
public struct NightlyRecoveryResolver: Sendable {
    public var priority: SourcePriority
    /// A source's night counts only when it is at least this share of the longest night another source saw
    /// (once that one is a real night): a nap mistaken for the night must not win by priority.
    public var plausibleShare = 0.5
    public var minimumNightSeconds: TimeInterval = 3 * 3600

    public init(priority: SourcePriority = .defaultNightly) {
        self.priority = priority
    }

    public func resolve(_ records: [NightlyRecovery]) -> [ResolvedNight] {
        Dictionary(grouping: records.filter { !$0.isNap }, by: \.night)
            .map { _, nightRecords in resolveNight(nightRecords) }
            .sorted { $0.night < $1.night }
    }

    /// Hours of naps per night they count toward: a nap ending before noon belongs to the night ending that
    /// morning, a later one to the coming night. Naps inside a resolved main sleep are left out (a source that split
    /// the night must not count it twice); per night only the naps of the highest-priority source with naps count.
    public func naps(_ records: [NightlyRecovery], nights: [ResolvedNight], timeZone: TimeZone) -> [LocalDate: Double] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let mains = Dictionary(nights.map { ($0.night, $0.recovery) }, uniquingKeysWith: { first, _ in first })
        let attributed = records.filter(\.isNap).compactMap { nap -> (LocalDate, NightlyRecovery)? in
            let endDay = LocalDate(nap.sleepEnd, in: timeZone)
            let target = calendar.component(.hour, from: nap.sleepEnd) < 12 ? endDay : endDay.adding(days: 1)
            for key in [target, target.adding(days: -1)] {
                if let main = mains[key], nap.sleepStart < main.sleepEnd, nap.sleepEnd > main.sleepStart { return nil }
            }
            return (target, nap)
        }
        return Dictionary(grouping: attributed, by: \.0).compactMapValues { entries in
            let naps = entries.map(\.1)
            guard let best = naps.map({ priority.rank(of: $0.source) }).min() else { return nil }
            return naps.filter { priority.rank(of: $0.source) == best }.map(\.sleepDuration).reduce(0, +) / 3600
        }
    }

    private func resolveNight(_ all: [NightlyRecovery]) -> ResolvedNight {
        let longest = all.map(\.sleepDuration).max() ?? 0
        let records = longest >= minimumNightSeconds ? all.filter { $0.sleepDuration >= plausibleShare * longest } : all
        let ordered = records.sorted { a, b in
            let rankA = priority.rank(of: a.source), rankB = priority.rank(of: b.source)
            if rankA != rankB { return rankA < rankB }
            if a.sleepDuration != b.sleepDuration { return a.sleepDuration > b.sleepDuration }
            return a.ref < b.ref
        }
        var merged = ordered[0]
        var contributors = [merged.ref]
        for fallback in ordered.dropFirst() {
            var used = false
            if merged.hrv == nil, let hrv = fallback.hrv {
                merged.hrv = hrv
                merged.hrvMetric = fallback.hrvMetric
                merged.hrvSeries = fallback.hrvSeries
                used = true
            }
            if merged.lowestHeartRate == nil, let value = fallback.lowestHeartRate {
                merged.lowestHeartRate = value
                used = true
            }
            if merged.averageHeartRate == nil, let value = fallback.averageHeartRate {
                merged.averageHeartRate = value
                used = true
            }
            if merged.temperatureDeviation == nil, let value = fallback.temperatureDeviation {
                merged.temperatureDeviation = value
                used = true
            }
            if merged.respiratoryRate == nil, let value = fallback.respiratoryRate {
                merged.respiratoryRate = value
                used = true
            }
            if merged.oxygenSaturation == nil, let value = fallback.oxygenSaturation {
                merged.oxygenSaturation = value
                used = true
            }
            if merged.timeInBed == nil, let value = fallback.timeInBed {
                merged.timeInBed = value
                used = true
            }
            if used { contributors.append(fallback.ref) }
        }
        return ResolvedNight(recovery: merged, sources: contributors)
    }
}
