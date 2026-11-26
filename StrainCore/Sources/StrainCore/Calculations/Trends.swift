import Foundation

public enum TrendMetric: String, Sendable, CaseIterable, Hashable {
    case restingHeartRate
    case walkingHeartRate
    case heartRateRecovery
    case hrv
}

public struct MonthlyValue: Hashable, Sendable {
    /// First day of the month.
    public var month: LocalDate
    public var median: Double
    public var count: Int
}

/// One row of the comparison: a medication phase, the days without medication, or a calendar year.
public struct ComparisonGroup: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case phase(MedicationPhase)
        case withoutMedication
        case year(Int)
    }

    public var kind: Kind
    /// First and last day with data.
    public var first: LocalDate?
    public var last: LocalDate?
    /// Nights with a resting HR or HRV value.
    public var nights: Int
    public var medians: [TrendMetric: Double]
    /// Rows compare against this one (no medication), or for years against the previous year.
    public var isReference: Bool
}

public struct TrendSummary: Hashable, Sendable {
    public var restingHeartRateByMonth: [MonthlyValue]
    public var walkingHeartRateByMonth: [MonthlyValue]
    public var heartRateRecoveryByMonth: [MonthlyValue]
    public var hrvByMonth: [MonthlyValue]
    public var latestVO2Max: VitalSample?
    /// HRV of one metric only (Oura rMSSD and HealthKit SDNN are never mixed): the most common one.
    public var hrvMetric: HRVMetric?
    /// Newest first.
    public var comparison: [ComparisonGroup]
    /// Medians of the last `recentDays` days, for the tiles.
    public var recent: [TrendMetric: Double]
}

/// Medians per medication phase (or per calendar year without phases) and per month.
public struct TrendCalculator: Sendable {
    public var schedule: MedicationSchedule
    public var recentDays: Int

    public init(schedule: MedicationSchedule, recentDays: Int = 30) {
        self.schedule = schedule
        self.recentDays = recentDays
    }

    public func summary(nights: [ResolvedNight], vitals: [VitalSample], today: LocalDate) -> TrendSummary {
        let hrvMetric = Dictionary(grouping: nights.filter { $0.recovery.hrv != nil }, by: \.recovery.hrvMetric)
            .max { ($0.value.count, $0.key.rawValue) < ($1.value.count, $1.key.rawValue) }?.key
        let values = dailyValues(nights: nights, vitals: vitals, hrvMetric: hrvMetric)
        let recentStart = today.adding(days: -(recentDays - 1))
        return TrendSummary(
            restingHeartRateByMonth: monthly(values[.restingHeartRate] ?? []),
            walkingHeartRateByMonth: monthly(values[.walkingHeartRate] ?? []),
            heartRateRecoveryByMonth: monthly(values[.heartRateRecovery] ?? []),
            hrvByMonth: monthly(values[.hrv] ?? []),
            latestVO2Max: vitals.filter { $0.kind == .vo2Max }.max { ($0.date, $0.ref) < ($1.date, $1.ref) },
            hrvMetric: hrvMetric,
            comparison: comparison(values),
            recent: values.compactMapValues { series in
                median(series.filter { $0.day >= recentStart && $0.day <= today }.map(\.value))
            }
        )
    }

    /// A vital on `day` (median of the day; heart rate recovery: the last value) and the median of the
    /// `recentDays` before it within the same medication segment.
    public func dayValue(_ kind: VitalKind, vitals: [VitalSample], on day: LocalDate) -> (value: Double?, baseline: Double?) {
        let samples = vitals.filter { $0.kind == kind }
        let today = samples.filter { $0.day == day }
        let value = kind == .heartRateRecovery ? today.max { $0.date < $1.date }?.value : median(today.map(\.value))
        let segment = schedule.segment(on: day)
        let window = day.adding(days: -recentDays)...day.adding(days: -1)
        let daily = Dictionary(grouping: samples.filter { window.contains($0.day) && segment.contains($0.day) }, by: \.day)
            .compactMap { median($0.value.map(\.value)) }
        return (value, daily.count >= 3 ? median(daily) : nil)
    }

    struct DayValue {
        let day: LocalDate
        let value: Double
    }

    /// One value per day and metric: nights give resting HR and HRV, vitals are the median of the day.
    func dailyValues(nights: [ResolvedNight], vitals: [VitalSample], hrvMetric: HRVMetric?) -> [TrendMetric: [DayValue]] {
        var result: [TrendMetric: [DayValue]] = [:]
        result[.restingHeartRate] = nights.compactMap { night in night.recovery.lowestHeartRate.map { DayValue(day: night.night, value: $0) } }
        result[.hrv] = nights.compactMap { night in
            guard night.recovery.hrvMetric == hrvMetric, let hrv = night.recovery.hrv else { return nil }
            return DayValue(day: night.night, value: hrv)
        }
        for (metric, kind) in [(TrendMetric.walkingHeartRate, VitalKind.walkingHeartRate), (.heartRateRecovery, .heartRateRecovery)] {
            result[metric] = Dictionary(grouping: vitals.filter { $0.kind == kind }, by: \.day)
                .compactMap { day, samples in median(samples.map(\.value)).map { DayValue(day: day, value: $0) } }
                .sorted { $0.day < $1.day }
        }
        return result
    }

    func monthly(_ values: [DayValue]) -> [MonthlyValue] {
        Dictionary(grouping: values) { LocalDate(year: $0.day.year, month: $0.day.month, day: 1) }
            .map { month, values in MonthlyValue(month: month, median: median(values.map(\.value))!, count: values.count) }
            .sorted { $0.month < $1.month }
    }

    func comparison(_ values: [TrendMetric: [DayValue]]) -> [ComparisonGroup] {
        if schedule.isEmpty {
            let years = Set(values.values.flatMap { $0.map(\.day.year) })
            return years.sorted(by: >).map { year in
                group(.year(year), values: values) { $0.year == year }
            }
            .filter { !$0.medians.isEmpty }
        }
        let phases = schedule.segments.compactMap(\.phase).reversed().map { phase in
            let segment = schedule.segments.first { $0.phase?.id == phase.id }!
            return group(.phase(phase), values: values) { segment.contains($0) }
        }
        var without = group(.withoutMedication, values: values) { schedule.phase(on: $0) == nil }
        without.isReference = true
        return (phases + [without]).filter { !$0.medians.isEmpty }
    }

    private func group(_ kind: ComparisonGroup.Kind, values: [TrendMetric: [DayValue]], where included: (LocalDate) -> Bool) -> ComparisonGroup {
        let selected = values.mapValues { $0.filter { included($0.day) } }
        let days = selected.values.flatMap { $0.map(\.day) }
        let nightDays = Set(((selected[.restingHeartRate] ?? []) + (selected[.hrv] ?? [])).map(\.day))
        return ComparisonGroup(
            kind: kind, first: days.min(), last: days.max(), nights: nightDays.count,
            medians: selected.compactMapValues { median($0.map(\.value)) },
            isReference: false
        )
    }
}
