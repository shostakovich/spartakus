import Foundation

public enum MedicationKind: String, Codable, Sendable, CaseIterable {
    case betaBlocker
    /// A break from a medication: its own baseline, but calculated like no medication.
    case pause
    case other
}

public enum MaxHeartRateSource: String, Codable, Sendable, CaseIterable {
    /// 208 − 0.7 × age.
    case formula
    /// The held peaks of the trainings of the same phase (`MaxHeartRateConfig`).
    case workouts
    case manual
}

/// A stretch of days with the same medication. Every phase gets its own baselines for resting HR,
/// recovery and (optionally) max HR.
public struct MedicationPhase: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var kind: MedicationKind
    public var start: LocalDate
    /// Last day of the phase, inclusive; nil while it is still running.
    public var end: LocalDate?
    public var maxHeartRateSource: MaxHeartRateSource
    /// Used when `maxHeartRateSource` is `.manual`.
    public var maxHeartRate: Double?
    /// Replaces the resting HR baseline from this phase's nights.
    public var restingHeartRate: Double?
    public var note: String?

    public init(id: UUID = UUID(), kind: MedicationKind, start: LocalDate, end: LocalDate? = nil,
                maxHeartRateSource: MaxHeartRateSource = .workouts, maxHeartRate: Double? = nil,
                restingHeartRate: Double? = nil, note: String? = nil) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.maxHeartRateSource = maxHeartRateSource
        self.maxHeartRate = maxHeartRate
        self.restingHeartRate = restingHeartRate
        self.note = note
    }

    public var isBetaBlocker: Bool { kind == .betaBlocker }
}

/// All thresholds of the medication mode in one place. They are assumptions from the mockup, not
/// medical constants, and deliberately not persisted, so a changed default reaches every device.
public struct MedicationConfig: Sendable, Hashable {
    /// A resting HR this far (bpm, exclusive) from the baseline counts as a jump.
    public var jumpThreshold = 5.0
    /// Nights in a row that must deviate in the same direction.
    public var jumpNights = 3
    /// Nights before the jump that form its baseline (median).
    public var jumpBaselineDays = 30
    public var jumpMinimumBaselineNights = 7
    /// Trainings with a peak a day's window needs before its max HR is estimated from them.
    public var minimumWorkoutsForMaxHeartRate = 8
    public var maxHeartRate = MaxHeartRateConfig()
    /// In beta-blocker phases resting HR is capped by the drug, so its recovery weight is multiplied by this
    /// before the weights are normalised again.
    public var betaBlockerRestingHeartRateFactor = 1.0 / 3

    public init() {}
}

public struct MedicationSettings: Codable, Sendable, Hashable {
    public var phases: [MedicationPhase] = []
    /// Beta-blocker phases weigh resting HR with `config.betaBlockerRestingHeartRateFactor` in recovery.
    public var reduceRestingHeartRateWeight = true
    /// VO₂max is shown grey as an estimate in beta-blocker phases.
    public var markVO2MaxAsEstimate = true
    public var detectRestingHeartRateJumps = true
    public var config = MedicationConfig()

    public init(phases: [MedicationPhase] = []) {
        self.phases = phases
    }

    enum CodingKeys: String, CodingKey {
        case phases, reduceRestingHeartRateWeight, markVO2MaxAsEstimate, detectRestingHeartRateJumps
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        phases = try container.decodeIfPresent([MedicationPhase].self, forKey: .phases) ?? []
        reduceRestingHeartRateWeight = try container.decodeIfPresent(Bool.self, forKey: .reduceRestingHeartRateWeight) ?? true
        markVO2MaxAsEstimate = try container.decodeIfPresent(Bool.self, forKey: .markVO2MaxAsEstimate) ?? true
        detectRestingHeartRateJumps = try container.decodeIfPresent(Bool.self, forKey: .detectRestingHeartRateJumps) ?? true
    }

    public var schedule: MedicationSchedule { MedicationSchedule(phases) }
}

/// A run of days that share baselines: one phase, or the days between phases (no medication).
public struct PhaseSegment: Hashable, Sendable {
    public var phase: MedicationPhase?
    /// nil = open towards the past.
    public var start: LocalDate?
    /// nil = open towards the future.
    public var end: LocalDate?

    public init(phase: MedicationPhase?, start: LocalDate?, end: LocalDate?) {
        self.phase = phase
        self.start = start
        self.end = end
    }

    /// Everything, the only segment when no phase is entered.
    public static let unbounded = PhaseSegment(phase: nil, start: nil, end: nil)

    public func contains(_ day: LocalDate) -> Bool {
        if let start, day < start { return false }
        if let end, day > end { return false }
        return true
    }

    public var isBetaBlocker: Bool { phase?.isBetaBlocker == true }
}

/// Phases cut into a partition of the calendar. Overlaps resolve to the later start.
public struct MedicationSchedule: Sendable, Hashable {
    public let phases: [MedicationPhase]
    public let segments: [PhaseSegment]

    public init(_ phases: [MedicationPhase]) {
        let sorted = phases
            .filter { phase in phase.end.map { $0 >= phase.start } ?? true }
            .sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
        var phaseSegments: [PhaseSegment] = []
        for (index, phase) in sorted.enumerated() {
            let nextStart = sorted.dropFirst(index + 1).first { $0.start > phase.start }?.start
            if let last = phaseSegments.last, last.start == phase.start { phaseSegments.removeLast() }
            var end = phase.end
            if let nextStart { end = min(end ?? nextStart.adding(days: -1), nextStart.adding(days: -1)) }
            phaseSegments.append(PhaseSegment(phase: phase, start: phase.start, end: end))
        }

        var all: [PhaseSegment] = []
        var cursor: LocalDate?
        var openPast = true
        for segment in phaseSegments {
            let start = segment.start!
            if openPast {
                all.append(PhaseSegment(phase: nil, start: nil, end: start.adding(days: -1)))
                openPast = false
            } else if let cursor, cursor < start {
                all.append(PhaseSegment(phase: nil, start: cursor, end: start.adding(days: -1)))
            }
            all.append(segment)
            cursor = segment.end?.adding(days: 1)
        }
        if openPast {
            all = [.unbounded]
        } else if let cursor {
            all.append(PhaseSegment(phase: nil, start: cursor, end: nil))
        }
        self.phases = phaseSegments.compactMap(\.phase)
        segments = all
    }

    public var isEmpty: Bool { phases.isEmpty }

    public func segment(on day: LocalDate) -> PhaseSegment {
        segments.first { $0.contains(day) } ?? .unbounded
    }

    public func phase(on day: LocalDate) -> MedicationPhase? {
        segment(on: day).phase
    }

    /// The closest earlier phase of the same kind.
    public func previousPhase(like phase: MedicationPhase) -> MedicationPhase? {
        phases.last { $0.kind == phase.kind && $0.start < phase.start }
    }
}

/// How a training's peak and the max heart rate from trainings are found (DECISIONS.md, 8). Assumptions, not
/// medical constants; not persisted, so a changed default reaches every device.
public struct MaxHeartRateConfig: Sendable, Hashable {
    /// A peak is the highest heart rate held this long, within one source.
    public var holdSeconds: TimeInterval = 10
    /// Only sources that record at least this often inside a training give a peak; coarser ones can't show
    /// a held value.
    public var fineSpacing: TimeInterval = 10
    /// A peak reached by rising more than `maxRise` bpm within `riseSeconds` is a sensor artefact.
    public var maxRise = 25.0
    public var riseSeconds: TimeInterval = 5
    /// Two sources whose peaks of one training differ by more than this: the lower one counts.
    public var sourceSpread = 15.0
    /// A day's estimate reads the peaks of this many days up to it.
    public var windowDays = 730
    /// The estimate is the k-th highest peak of the window, k = `rankBase` + n / `rankStep`: a few outliers in a
    /// long history can't lift it.
    public var rankBase = 2
    public var rankStep = 50

    public init() {}

    public func rank(of count: Int) -> Int { rankBase + count / rankStep }
}

/// Finds a training's peak: the highest heart rate a fine source held for `holdSeconds`.
public struct WorkoutPeakFinder: Sendable {
    public var config: MaxHeartRateConfig
    public init(config: MaxHeartRateConfig = .init()) {
        self.config = config
    }

    /// nil when no fine source shows a plausible held peak inside `interval`.
    public func peak(_ samples: [HeartRateSample], in interval: DateInterval) -> Double? {
        // One run per source and app, as series keep them: two apps under one source must not hold a peak together.
        let bySource = Dictionary(grouping: samples.filter { interval.contains($0.timestamp) && (25...250).contains($0.bpm) }) {
            HeartRateSeriesKey(day: LocalDate(year: 2000, month: 1, day: 1), source: $0.source, bundleID: $0.sourceBundleID)
        }
        let peaks = bySource.values.compactMap { peak(ofOneSource: $0, in: interval) }
        guard let highest = peaks.max(), let lowest = peaks.min() else { return nil }
        return highest - lowest > config.sourceSpread ? lowest : highest
    }

    /// Whether a source records often enough inside a training to give a peak.
    public func isFine(_ times: [Date]) -> Bool {
        guard times.count >= 2 else { return false }
        let gaps = zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }
        return (median(gaps) ?? .infinity) <= config.fineSpacing
    }

    private func peak(ofOneSource samples: [HeartRateSample], in interval: DateInterval) -> Double? {
        var byTime: [Date: Double] = [:]
        for sample in samples { byTime[sample.timestamp] = max(byTime[sample.timestamp] ?? 0, sample.bpm) }
        let times = byTime.keys.sorted()
        let values = times.map { byTime[$0]! }
        guard isFine(times) else { return nil }
        var best: Double?
        for start in times.indices {
            guard let held = heldValue(from: start, times: times, values: values, end: interval.end), held > (best ?? 0) else { continue }
            // A jump into the window is an artefact (a spike pair, a moving strap), not the heart.
            let jumped = times[..<start].indices.reversed()
                .prefix { times[start].timeIntervalSince(times[$0]) <= config.riseSeconds }
                .contains { held - values[$0] > config.maxRise }
            if !jumped { best = held }
        }
        return best
    }

    /// The lowest value of the run that starts at `start` and holds for `holdSeconds` without a gap, using at
    /// least two samples; nil when the run breaks before.
    private func heldValue(from start: Int, times: [Date], values: [Double], end: Date) -> Double? {
        var lowest = Double.infinity
        var held: TimeInterval = 0
        for index in start..<times.count {
            lowest = min(lowest, values[index])
            let next = index + 1 < times.count ? times[index + 1] : end
            // A sample holds until the next one, but no longer than a fine source's spacing: two readings a minute
            // apart say nothing about the heart rate between them.
            let holdEnd = min(next, times[index].addingTimeInterval(config.fineSpacing), end)
            held += max(0, holdEnd.timeIntervalSince(times[index]))
            if held >= config.holdSeconds, index > start { return lowest }
            // A gap longer than a sample is held breaks the run.
            if holdEnd < next { return nil }
        }
        return nil
    }
}

/// One deduplicated training's held peak heart rate (`WorkoutPeakFinder`).
public struct WorkoutPeak: Codable, Hashable, Sendable {
    public var day: LocalDate
    public var bpm: Double

    public init(day: LocalDate, bpm: Double) {
        self.day = day
        self.bpm = bpm
    }
}

public struct MaxHeartRateEstimate: Hashable, Sendable {
    public enum Origin: Hashable, Sendable {
        case formula
        case manual
        case workouts(count: Int)
        /// Not enough workouts in this phase yet: the value of the last phase of the same kind.
        case previousPhase(MedicationPhase)
    }

    public var value: Double
    public var origin: Origin
}

public enum RestingHeartRateOrigin: Hashable, Sendable {
    case manual
    /// Median of nights in the same segment.
    case nights(count: Int)
    /// No night of this segment yet: all recent nights.
    case recentNights
    case fallback
}

/// Everything the heart-rate settings page shows for one day.
public struct HeartRateProfile: Hashable, Sendable {
    public var segment: PhaseSegment
    public var maxHeartRate: MaxHeartRateEstimate
    public var formulaMaxHeartRate: Double
    /// Estimate from this segment's workouts, nil below the minimum count.
    public var workoutMaxHeartRate: Double?
    public var workoutCount: Int
    /// The value the phase would use until it has enough workouts.
    public var interimMaxHeartRate: MaxHeartRateEstimate
    public var resting: Double
    public var restingOrigin: RestingHeartRateOrigin
    public var nightBaselineResting: Double?

    public var bounds: HeartRateBounds { HeartRateBounds(max: maxHeartRate.value, resting: resting) }
    public var zones: HeartRateZones { HeartRateZones(maxHeartRate: maxHeartRate.value) }
}

/// Max HR and resting HR per medication phase. Without phases this is exactly the profile's values.
public struct PhaseBoundsResolver: Sendable {
    public var profile: UserProfile
    public var medication: MedicationSettings
    public var schedule: MedicationSchedule

    public init(profile: UserProfile, medication: MedicationSettings) {
        self.profile = profile
        self.medication = medication
        schedule = medication.schedule
    }

    public func bounds(nights: [ResolvedNight], asOf day: LocalDate, workoutPeaks: [WorkoutPeak]) -> HeartRateBounds {
        let segment = schedule.segment(on: day)
        return HeartRateBounds(max: maxHeartRate(in: segment, asOf: day, workoutPeaks: workoutPeaks).value,
                               resting: resting(in: segment, nights: nights, asOf: day).value)
    }

    public func profile(nights: [ResolvedNight], asOf day: LocalDate, workoutPeaks: [WorkoutPeak]) -> HeartRateProfile {
        let segment = schedule.segment(on: day)
        let estimate = workoutEstimate(in: segment, asOf: day, workoutPeaks: workoutPeaks)
        let resting = resting(in: segment, nights: nights, asOf: day)
        return HeartRateProfile(
            segment: segment,
            maxHeartRate: maxHeartRate(in: segment, asOf: day, workoutPeaks: workoutPeaks),
            formulaMaxHeartRate: profile.estimatedMaxHeartRate,
            workoutMaxHeartRate: estimate.value, workoutCount: estimate.count,
            interimMaxHeartRate: interim(for: segment.phase, workoutPeaks: workoutPeaks),
            resting: resting.value, restingOrigin: resting.origin,
            nightBaselineResting: RestingHeartRateBaseline.estimate(from: nights, asOf: day, in: segment)
        )
    }

    /// The max heart rate of `day`, which lies in `segment`.
    public func maxHeartRate(in segment: PhaseSegment, asOf day: LocalDate, workoutPeaks: [WorkoutPeak]) -> MaxHeartRateEstimate {
        guard let phase = segment.phase else {
            switch profile.maxHeartRateSource {
            case .formula:
                return MaxHeartRateEstimate(value: profile.estimatedMaxHeartRate, origin: .formula)
            case .manual:
                return profile.maxHeartRateOverride.map { MaxHeartRateEstimate(value: $0, origin: .manual) }
                    ?? MaxHeartRateEstimate(value: profile.estimatedMaxHeartRate, origin: .formula)
            case .workouts:
                let estimate = workoutEstimate(in: segment, asOf: day, workoutPeaks: workoutPeaks)
                return estimate.value.map { MaxHeartRateEstimate(value: $0, origin: .workouts(count: estimate.count)) }
                    ?? MaxHeartRateEstimate(value: profile.estimatedMaxHeartRate, origin: .formula)
            }
        }
        switch phase.maxHeartRateSource {
        case .formula:
            return MaxHeartRateEstimate(value: profile.estimatedMaxHeartRate, origin: .formula)
        case .manual:
            if let value = phase.maxHeartRate { return MaxHeartRateEstimate(value: value, origin: .manual) }
            return interim(for: phase, workoutPeaks: workoutPeaks)
        case .workouts:
            let estimate = workoutEstimate(in: segment, asOf: day, workoutPeaks: workoutPeaks)
            if let value = estimate.value { return MaxHeartRateEstimate(value: value, origin: .workouts(count: estimate.count)) }
            return interim(for: phase, workoutPeaks: workoutPeaks)
        }
    }

    /// The last phase of the same kind as it stood on its last day, else the formula.
    private func interim(for phase: MedicationPhase?, workoutPeaks: [WorkoutPeak]) -> MaxHeartRateEstimate {
        guard let phase, let previous = schedule.previousPhase(like: phase),
              let segment = schedule.segments.first(where: { $0.phase?.id == previous.id }),
              let last = segment.end ?? previous.end else {
            return MaxHeartRateEstimate(value: profile.estimatedMaxHeartRate, origin: .formula)
        }
        let value = maxHeartRate(in: segment, asOf: last, workoutPeaks: workoutPeaks).value
        return MaxHeartRateEstimate(value: value, origin: .previousPhase(previous))
    }

    /// The k-th highest peak of the window up to `day` within `segment` (`MaxHeartRateConfig`). A window with too
    /// few peaks takes the last valid estimate before it, else the segment's first one after it, so the early days
    /// of a history or phase don't fall back to the formula once enough trainings followed. `count` is the number
    /// of peaks the value came from (or the window has, without one).
    public func workoutEstimate(in segment: PhaseSegment, asOf day: LocalDate, workoutPeaks: [WorkoutPeak]) -> (value: Double?, count: Int) {
        let config = medication.config
        let peaks = workoutPeaks.filter { segment.contains($0.day) }.sorted { $0.day < $1.day }
        let days = peaks.map(\.day)
        /// Peaks in (date − window, date].
        func window(_ date: LocalDate) -> ArraySlice<WorkoutPeak> {
            let upper = days.partitioningIndex { $0 > date }
            let lower = days.partitioningIndex { $0 > date.adding(days: -config.maxHeartRate.windowDays) }
            return peaks[lower..<max(lower, upper)]
        }
        func estimate(_ date: LocalDate) -> (value: Double, count: Int)? {
            let values = window(date).map(\.bpm).sorted(by: >)
            guard values.count >= config.minimumWorkoutsForMaxHeartRate else { return nil }
            return (values[min(values.count, config.maxHeartRate.rank(of: values.count)) - 1].rounded(), values.count)
        }
        if let current = estimate(day) { return current }
        let earlier = days.indices.reversed().lazy.filter { days[$0] <= day }.compactMap { estimate(days[$0]) }.first
        let later = days.indices.lazy.filter { days[$0] > day }.compactMap { estimate(days[$0]) }.first
        guard let fallback = earlier ?? later else { return (nil, window(day).count) }
        return fallback
    }

    private func resting(in segment: PhaseSegment, nights: [ResolvedNight], asOf day: LocalDate) -> (value: Double, origin: RestingHeartRateOrigin) {
        let manual = segment.phase == nil ? profile.restingHeartRateOverride : segment.phase?.restingHeartRate
        if let manual { return (manual, .manual) }
        if let value = RestingHeartRateBaseline.estimate(from: nights, asOf: day, in: segment) {
            let count = RestingHeartRateBaseline.nights(from: nights, asOf: day, in: segment).count
            return (value, .nights(count: count))
        }
        if segment != .unbounded, let value = RestingHeartRateBaseline.estimate(from: nights, asOf: day) {
            return (value, .recentNights)
        }
        return (60, .fallback)
    }
}

/// Resting HR far from the baseline for several nights in a row: maybe the medication changed.
public struct RestingHeartRateJump: Hashable, Sendable {
    /// First night of the run.
    public var since: LocalDate
    public var nights: Int
    public var baseline: Double
    /// Median of the last `config.jumpNights` nights.
    public var recent: Double
    public var delta: Double { recent - baseline }
}

public struct RestingHeartRateJumpDetector: Sendable {
    public var config: MedicationConfig

    public init(config: MedicationConfig = .init()) {
        self.config = config
    }

    /// Compares the last `jumpNights` nights up to `day` with the median of the nights before them,
    /// counting only nights of `segment`.
    public func detect(nights: [ResolvedNight], asOf day: LocalDate, segment: PhaseSegment = .unbounded) -> RestingHeartRateJump? {
        let byDay = Dictionary(nights.compactMap { night in
            night.recovery.lowestHeartRate.map { (night.night, $0) }
        }, uniquingKeysWith: { first, _ in first })
        let recentDays = (0..<config.jumpNights).map { day.adding(days: -$0) }
        guard recentDays.allSatisfy(segment.contains) else { return nil }
        let recent = recentDays.compactMap { byDay[$0] }
        guard recent.count == config.jumpNights else { return nil }

        let baselineEnd = day.adding(days: -config.jumpNights)
        let baselineValues = LocalDate.range(baselineEnd.adding(days: -(config.jumpBaselineDays - 1)), through: baselineEnd)
            .filter(segment.contains)
            .compactMap { byDay[$0] }
        guard baselineValues.count >= config.jumpMinimumBaselineNights, let baseline = median(baselineValues) else { return nil }

        let deviations = recent.map { $0 - baseline }
        let direction: Double
        if deviations.allSatisfy({ $0 > config.jumpThreshold }) {
            direction = 1
        } else if deviations.allSatisfy({ $0 < -config.jumpThreshold }) {
            direction = -1
        } else {
            return nil
        }

        var since = recentDays.last!
        while let value = byDay[since.adding(days: -1)], segment.contains(since.adding(days: -1)),
              (value - baseline) * direction > config.jumpThreshold, since.days(until: day) < config.jumpBaselineDays {
            since = since.adding(days: -1)
        }
        return RestingHeartRateJump(since: since, nights: since.days(until: day) + 1, baseline: baseline, recent: median(recent)!)
    }
}

extension Array {
    /// The first index whose element satisfies `belongs`, for an array where all elements that satisfy it come last.
    func partitioningIndex(where belongs: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if belongs(self[mid]) { high = mid } else { low = mid + 1 }
        }
        return low
    }
}

func median(_ values: [Double]) -> Double? {
    let sorted = values.sorted()
    guard !sorted.isEmpty else { return nil }
    let mid = sorted.count / 2
    return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
}
