import Foundation

public struct ResolvedNight: Hashable, Sendable {
    public var recovery: NightlyRecovery
    public var sources: [SourceRef]

    public var night: LocalDate { recovery.night }
}

/// One record per night: the highest-priority source wins, missing fields are filled from lower-priority ones.
public struct NightlyRecoveryResolver: Sendable {
    public var priority: SourcePriority

    public init(priority: SourcePriority = .defaultNightly) {
        self.priority = priority
    }

    public func resolve(_ records: [NightlyRecovery]) -> [ResolvedNight] {
        Dictionary(grouping: records, by: \.night)
            .map { _, nightRecords in resolveNight(nightRecords) }
            .sorted { $0.night < $1.night }
    }

    private func resolveNight(_ records: [NightlyRecovery]) -> ResolvedNight {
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
