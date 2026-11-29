import Foundation

public enum TagKey: Hashable, Codable, Sendable {
    case manual(String)
    case auto(AutoTag)

    public var isAuto: Bool { if case .auto = self { true } else { false } }
}

/// What a tag on day D is compared with: the night that ends on D + 1.
public enum ImpactMetric: String, CaseIterable, Sendable, Hashable {
    /// Recovery points (0–100).
    case recovery
    /// ms of the most common HRV metric.
    case hrv
    /// Lowest heart rate of the night, bpm.
    case restingHeartRate
    /// Minutes asleep.
    case sleepDuration
    /// Clock time of the lowest heart rate, minutes on the `SleepClock` axis.
    case nadirTime
}

/// The morning after day D.
public struct DayOutcome: Hashable, Sendable {
    public var day: LocalDate
    public var values: [ImpactMetric: Double]

    public init(day: LocalDate, values: [ImpactMetric: Double]) {
        self.day = day
        self.values = values
    }
}

public enum ImpactStatus: Hashable, Sendable {
    /// The interval excludes 0.
    case clear
    case uncertain
    /// Fewer than the minimum days with or without the tag.
    case tooFew
}

public struct TagImpact: Hashable, Sendable {
    public var tag: TagKey
    public var metric: ImpactMetric
    public var withCount: Int
    public var withoutCount: Int
    public var meanWith: Double?
    public var meanWithout: Double?
    /// Mean with − mean without.
    public var difference: Double?
    /// ~95 % interval of the difference (Welch).
    public var interval: ClosedRange<Double>?
    public var status: ImpactStatus

    public init(tag: TagKey, metric: ImpactMetric, withCount: Int, withoutCount: Int, meanWith: Double? = nil, meanWithout: Double? = nil,
                difference: Double? = nil, interval: ClosedRange<Double>? = nil, status: ImpactStatus) {
        self.tag = tag
        self.metric = metric
        self.withCount = withCount
        self.withoutCount = withoutCount
        self.meanWith = meanWith
        self.meanWithout = meanWithout
        self.difference = difference
        self.interval = interval
        self.status = status
    }

    public var relativeDifference: Double? {
        guard let difference, let meanWithout, meanWithout != 0 else { return nil }
        return difference / meanWithout
    }

    /// Days still missing until both groups have the minimum.
    public func missingDays(minimum: Int) -> Int { max(0, minimum - withCount, minimum - withoutCount) }
}

public struct TagSample: Hashable, Sendable {
    /// Days that count: yes or no is known.
    public var eligible: Set<LocalDate>
    /// Eligible days with the tag.
    public var tagged: Set<LocalDate>

    public init(eligible: Set<LocalDate>, tagged: Set<LocalDate>) {
        self.eligible = eligible
        self.tagged = tagged.intersection(eligible)
    }
}

public struct ImpactConfig: Sendable, Hashable {
    public var minimumDays = 5
    /// Two-sided quantile of the t distribution: 0.975 for a 95 % interval.
    public var quantile = 0.975

    public init() {}
}

/// Mean difference with vs. without a tag plus a Welch interval. A correlation, not a cause.
public struct ImpactAnalyzer: Sendable {
    public var config: ImpactConfig

    public init(config: ImpactConfig = .init()) {
        self.config = config
    }

    public func impact(of tag: TagKey, sample: TagSample, outcomes: [LocalDate: DayOutcome], metric: ImpactMetric) -> TagImpact {
        var with: [Double] = [], without: [Double] = []
        for day in sample.eligible {
            guard let value = outcomes[day]?.values[metric] else { continue }
            if sample.tagged.contains(day) { with.append(value) } else { without.append(value) }
        }
        var result = TagImpact(tag: tag, metric: metric, withCount: with.count, withoutCount: without.count,
                               meanWith: mean(with), meanWithout: mean(without), difference: nil, interval: nil, status: .tooFew)
        guard with.count >= config.minimumDays, without.count >= config.minimumDays,
              let meanWith = result.meanWith, let meanWithout = result.meanWithout else { return result }
        let difference = meanWith - meanWithout
        let varianceWith = variance(with, mean: meanWith) / Double(with.count)
        let varianceWithout = variance(without, mean: meanWithout) / Double(without.count)
        let standardError = (varianceWith + varianceWithout).squareRoot()
        // Welch–Satterthwaite degrees of freedom.
        let denominator = varianceWith * varianceWith / Double(with.count - 1) + varianceWithout * varianceWithout / Double(without.count - 1)
        let df = denominator > 0 ? (varianceWith + varianceWithout) * (varianceWith + varianceWithout) / denominator : Double(with.count + without.count - 2)
        let margin = Self.tQuantile(config.quantile, degreesOfFreedom: df) * standardError
        result.difference = difference
        result.interval = (difference - margin)...(difference + margin)
        result.status = difference - margin > 0 || difference + margin < 0 ? .clear : .uncertain
        return result
    }

    /// Quantile of Student's t distribution (Cornish–Fisher expansion around the normal quantile; within 0.01
    /// of the exact value from 3 degrees of freedom on).
    static func tQuantile(_ p: Double, degreesOfFreedom df: Double) -> Double {
        let z = normalQuantile(p)
        let n = max(1, df)
        let z3 = z * z * z, z5 = z3 * z * z, z7 = z5 * z * z, z9 = z7 * z * z
        return z + (z3 + z) / (4 * n)
            + (5 * z5 + 16 * z3 + 3 * z) / (96 * n * n)
            + (3 * z7 + 19 * z5 + 17 * z3 - 15 * z) / (384 * n * n * n)
            + (79 * z9 + 776 * z7 + 1482 * z5 - 1920 * z3 - 945 * z) / (92160 * n * n * n * n)
    }

    /// Acklam's rational approximation of the inverse normal CDF.
    static func normalQuantile(_ p: Double) -> Double {
        let a = [-3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02, 1.383577518672690e+02, -3.066479806614716e+01, 2.506628277459239e+00]
        let b = [-5.447609879822406e+01, 1.615858368580409e+02, -1.556989798598866e+02, 6.680131188771972e+01, -1.328068155288572e+01]
        let c = [-7.784894002430293e-03, -3.223964580411365e-01, -2.400758277161838e+00, -2.549732539343734e+00, 4.374664141464968e+00, 2.938163982698783e+00]
        let d = [7.784695709041462e-03, 3.224671290700398e-01, 2.445134137142996e+00, 3.754408661907416e+00]
        let low = 0.02425
        if p < low {
            let q = (-2 * log(p)).squareRoot()
            return (((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1)
        }
        if p > 1 - low { return -normalQuantile(1 - p) }
        let q = p - 0.5, r = q * q
        return (((((a[0] * r + a[1]) * r + a[2]) * r + a[3]) * r + a[4]) * r + a[5]) * q
            / (((((b[0] * r + b[1]) * r + b[2]) * r + b[3]) * r + b[4]) * r + 1)
    }

    private func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private func variance(_ values: [Double], mean: Double) -> Double {
        guard values.count > 1 else { return 0 }
        return values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count - 1)
    }
}

// MARK: Everything the journal pages show

/// A training as the journal sees it: its day, the category of its primary recording and its span.
public struct JournalWorkout: Hashable, Sendable {
    public var day: LocalDate
    public var category: ActivityCategory
    public var start: Date
    public var end: Date

    public init(day: LocalDate, category: ActivityCategory, start: Date, end: Date) {
        self.day = day
        self.category = category
        self.start = start
        self.end = end
    }

    public init(_ cluster: WorkoutCluster, timeZone: TimeZone) {
        self.init(day: cluster.localDay(fallback: timeZone), category: cluster.primary.category, start: cluster.start, end: cluster.end)
    }

    /// Cached trainings from before `primaryCategory` fall back to the training's category.
    public init(_ training: Training) {
        self.init(day: training.day, category: training.primaryCategory ?? training.category, start: training.start, end: training.end)
    }
}

public struct JournalHistoryInput: Sendable {
    public var nights: [NightlyRecovery]
    public var loads: [DailyLoad]
    /// Every training of the history.
    public var workouts: [JournalWorkout]
    public var mindful: [MindfulSession]
    /// Lowest heart rate per night (keyed by wake-up day), cached with the daily loads.
    public var nadirs: [LocalDate: NightNadir]
    public var journal: Journal

    public init(nights: [NightlyRecovery], loads: [DailyLoad], workouts: [JournalWorkout], mindful: [MindfulSession],
                nadirs: [LocalDate: NightNadir], journal: Journal) {
        self.nights = nights
        self.loads = loads
        self.workouts = workouts
        self.mindful = mindful
        self.nadirs = nadirs
        self.journal = journal
    }
}

public struct JournalInsights: Hashable, Sendable {
    public var facts: [LocalDate: DayFacts]
    public var autoTags: [LocalDate: [AutoTagMatch]]
    public var samples: [TagKey: TagSample]
    /// Keyed by the tag day D (values of the night ending on D + 1).
    public var outcomes: [LocalDate: DayOutcome]
    /// Per metric every tag that was set at least once.
    public var impacts: [ImpactMetric: [TagImpact]]
    public var journalDays: Int
    /// First day an auto tag could be judged.
    public var firstAutoTagDay: LocalDate?
    public var minimumDays: Int

    public func impact(_ tag: TagKey, _ metric: ImpactMetric) -> TagImpact? {
        impacts[metric]?.first { $0.tag == tag }
    }

    /// Auto tags of a day that the user has not turned off.
    public func activeAutoTags(on day: LocalDate, journal: Journal) -> [AutoTagMatch] {
        let rejected = journal.entry(on: day)?.rejectedAutoTags ?? []
        return (autoTags[day] ?? []).filter { !rejected.contains($0.tag) }
    }

    /// Days with the tag, newest first.
    public func taggedDays(_ tag: TagKey) -> [LocalDate] {
        (samples[tag]?.tagged ?? []).sorted(by: >)
    }

    /// The tags of a day (manual on saved days, active auto tags), for "Zuletzt".
    public func tags(on day: LocalDate, journal: Journal) -> [TagKey] {
        let manual = journal.entry(on: day).map { $0.confirmed ? $0.tags.sorted().map(TagKey.manual) : [] } ?? []
        return manual + activeAutoTags(on: day, journal: journal).map { .auto($0.tag) }
    }
}

extension MetricsEngine {
    public func journalInsights(_ input: JournalHistoryInput, autoTags tagger: AutoTagger = .init(),
                                impact analyzer: ImpactAnalyzer = .init()) -> JournalInsights {
        let nights = resolvedNights(input.nights)
        let exertions = exertions(input.loads)
        let recoveries = recoveryHistory(nights: nights, loads: input.loads, naps: naps(input.nights, nights: nights))
        let byNight = Dictionary(nights.map { ($0.night, $0) }, uniquingKeysWith: { first, _ in first })

        // Facts per day.
        let regularity = SleepRegularityCalculator(config: sleepConfig, timeZone: timeZone)
        let times = Dictionary(nights.map { ($0.night, regularity.times($0)) }, uniquingKeysWith: { first, _ in first })
        let workoutsByDay = Dictionary(grouping: input.workouts, by: \.day)
        let mindfulByDay = Dictionary(grouping: input.mindful, by: \.day)
        let firstMindful = input.mindful.map(\.day).min()
        var days = Set(exertions.keys)
        days.formUnion(nights.map { $0.night.adding(days: -1) })
        days.formUnion(mindfulByDay.keys)
        var facts: [LocalDate: DayFacts] = [:]
        for day in days {
            let next = day.adding(days: 1)
            var delta: Double?
            if let tonight = times[next] {
                let previous = (1...sleepConfig.regularityNights).compactMap { times[next.adding(days: -$0)]?.start }
                if previous.count >= sleepConfig.minimumRegularityNights, let usual = median(previous) { delta = tonight.start - usual }
            }
            facts[day] = DayFacts(
                day: day, exertion: exertions[day],
                workouts: (workoutsByDay[day] ?? []).map { WorkoutFact(category: $0.category, start: $0.start, end: $0.end) },
                mindfulMinutes: firstMindful.flatMap { day >= $0 ? (mindfulByDay[day] ?? []).map(\.minutes).reduce(0, +) : nil },
                nextSleepStart: byNight[next]?.recovery.sleepStart, bedtimeDeltaMinutes: delta
            )
        }

        // Outcomes: the night after the day.
        let hrvMetric = Dictionary(grouping: nights.filter { $0.recovery.hrv != nil }, by: \.recovery.hrvMetric)
            .max { $0.value.count < $1.value.count }?.key
        var outcomes: [LocalDate: DayOutcome] = [:]
        for night in nights {
            var values: [ImpactMetric: Double] = [:]
            if let score = recoveries[night.night]?.score { values[.recovery] = score.value }
            if let hrv = night.recovery.hrv, night.recovery.hrvMetric == hrvMetric { values[.hrv] = hrv }
            if let lowest = night.recovery.lowestHeartRate { values[.restingHeartRate] = lowest }
            values[.sleepDuration] = night.recovery.sleepDuration / 60
            if let nadir = input.nadirs[night.night] {
                values[.nadirTime] = SleepClock.minutes(nadir.time, night: night.night, timeZone: timeZone)
            }
            let day = night.night.adding(days: -1)
            outcomes[day] = DayOutcome(day: day, values: values)
        }

        // Samples per tag.
        var autoTags: [LocalDate: [AutoTagMatch]] = [:]
        var samples: [TagKey: TagSample] = [:]
        var autoEligible: [AutoTag: Set<LocalDate>] = [:]
        var autoTagged: [AutoTag: Set<LocalDate>] = [:]
        for (day, dayFacts) in facts {
            let matches = tagger.matches(dayFacts)
            if !matches.isEmpty { autoTags[day] = matches }
            let rejected = input.journal.entry(on: day)?.rejectedAutoTags ?? []
            for tag in AutoTag.allCases where tagger.isJudgeable(tag, dayFacts) {
                autoEligible[tag, default: []].insert(day)
                if matches.contains(where: { $0.tag == tag }) && !rejected.contains(tag) { autoTagged[tag, default: []].insert(day) }
            }
        }
        for tag in AutoTag.allCases {
            samples[.auto(tag)] = TagSample(eligible: autoEligible[tag] ?? [], tagged: autoTagged[tag] ?? [])
        }
        let confirmed = input.journal.entries.values.filter(\.confirmed)
        for tag in input.journal.catalog + input.journal.customTags.values.filter(\.isArchived) {
            let eligible = confirmed.filter { entry in tag.createdAt.map { entry.modifiedAt >= $0 } ?? true }
            samples[.manual(tag.id)] = TagSample(eligible: Set(eligible.map(\.day)),
                                                 tagged: Set(eligible.filter { $0.tags.contains(tag.id) }.map(\.day)))
        }

        var impacts: [ImpactMetric: [TagImpact]] = [:]
        for metric in ImpactMetric.allCases {
            impacts[metric] = samples.filter { !$0.value.tagged.isEmpty }
                .map { analyzer.impact(of: $0.key, sample: $0.value, outcomes: outcomes, metric: metric) }
                .sorted { ($0.difference ?? 0) < ($1.difference ?? 0) }
        }
        return JournalInsights(facts: facts, autoTags: autoTags, samples: samples, outcomes: outcomes, impacts: impacts,
                               journalDays: input.journal.confirmedDays,
                               firstAutoTagDay: autoEligible.values.compactMap { $0.min() }.min(),
                               minimumDays: analyzer.config.minimumDays)
    }
}
