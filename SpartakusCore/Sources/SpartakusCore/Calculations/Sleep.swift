import Foundation

/// All constants of the Schlaf feature. Assumptions, not medical constants, and like `MedicationConfig`
/// deliberately not persisted, so a changed default reaches every device.
public struct SleepConfig: Sendable, Hashable {
    /// Extra sleep per exertion point of the day before the night, in minutes.
    public var exertionMinutesPerPoint = 0.18
    /// Share of the debt before a night that the need of that night pays back.
    public var debtPaybackFraction = 0.2
    /// At most this much payback per night: a big debt is paid back over several nights, not in one
    /// 11-hour night.
    public var maximumPaybackHours = 0.75
    /// The bedtime stays within this many minutes of the usual one; a regular rhythm matters more than
    /// paying back debt in one go.
    public var bedtimeShiftLimitMinutes = 30.0
    /// Nights the debt is summed over.
    public var debtNights = 14
    /// Nights the usual sleep start and wake time (medians) come from.
    public var regularityNights = 14
    /// Nights of the same kind (workday / weekend) the learned wake time comes from.
    public var wakeTimeNights = 14
    /// Only nights this recent teach the wake time.
    public var wakeTimeLookbackDays = 90
    /// Used until nights with time in bed exist.
    public var defaultLatencyMinutes = 12.0
    /// Fewer nights than this before a night: no medians, no regularity.
    public var minimumRegularityNights = 3
    /// Window of the rolling heart-rate mean that finds the lowest point of the night.
    public var nadirWindowMinutes = 10.0

    public init() {}
}

/// What one night needed: base from the profile, an add-on for the exertion of the day before, and a payback
/// of the debt the night started with.
public struct SleepNeed: Hashable, Sendable {
    public var night: LocalDate
    public var baseHours: Double
    public var exertionHours: Double
    public var paybackHours: Double
    /// Debt before the night (after the night before).
    public var debtBeforeHours: Double
    /// Exertion of the day before the night; nil when unknown (then `exertionHours` is 0).
    public var previousDayExertion: Double?
    /// Naps that count toward this night (taken since the morning before it).
    public var napHours: Double = 0

    public var totalHours: Double { baseHours + exertionHours + paybackHours }
    /// What the night itself still has to bring after the naps.
    public var remainingHours: Double { max(0, totalHours - napHours) }
    /// Base plus exertion. Deficits against this (not the total) build the debt, so sleeping the full need
    /// including the payback actually reduces it.
    public var requiredHours: Double { baseHours + exertionHours }
}

public struct SleepDebtNight: Hashable, Sendable {
    public var night: LocalDate
    public var sleptHours: Double?
    /// Required − slept: positive = too short. nil for nights without data.
    public var deficitHours: Double?
    /// Running debt after this night (never below 0).
    public var debtHours: Double
}

/// Need and debt per night. Debt = running sum of (required − slept) over the last `debtNights` nights,
/// floored at 0 after every night. Nights without data add nothing. Slept = the night plus the naps that count
/// toward it.
public struct SleepNeedCalculator: Sendable {
    public var config: SleepConfig
    public var baseHours: Double
    private let slept: [LocalDate: Double]
    private let exertions: [LocalDate: Double]
    private let naps: [LocalDate: Double]

    /// `exertions`: day exertion per local day; the need of a night uses the day before it. `naps`: hours per night
    /// they count toward (`NightlyRecoveryResolver.naps`).
    public init(config: SleepConfig = .init(), baseHours: Double, nights: [ResolvedNight], exertions: [LocalDate: Double],
                naps: [LocalDate: Double] = [:]) {
        self.config = config
        self.baseHours = baseHours
        slept = Dictionary(nights.map { ($0.night, $0.recovery.sleepDuration / 3600 + (naps[$0.night] ?? 0)) },
                           uniquingKeysWith: { first, _ in first })
        self.exertions = exertions
        self.naps = naps
    }

    public func napHours(for night: LocalDate) -> Double { naps[night] ?? 0 }

    /// The night plus its naps; nil without a night.
    public func sleptHours(for night: LocalDate) -> Double? { slept[night] }

    public func requiredHours(for night: LocalDate) -> Double {
        baseHours + exertionHours(for: night).hours
    }

    private func exertionHours(for night: LocalDate) -> (hours: Double, exertion: Double?) {
        guard let exertion = exertions[night.adding(days: -1)] else { return (0, nil) }
        return (max(0, exertion) * config.exertionMinutesPerPoint / 60, exertion)
    }

    public func deficit(for night: LocalDate) -> Double? {
        slept[night].map { requiredHours(for: night) - $0 }
    }

    /// Debt after `night`, from the `debtNights` nights ending with it.
    public func debt(after night: LocalDate) -> Double {
        debtSeries(through: night).last?.debtHours ?? 0
    }

    public func need(for night: LocalDate) -> SleepNeed {
        let exertion = exertionHours(for: night)
        let debt = debt(after: night.adding(days: -1))
        return SleepNeed(night: night, baseHours: baseHours, exertionHours: exertion.hours,
                         paybackHours: payback(forDebt: debt), debtBeforeHours: debt, previousDayExertion: exertion.exertion,
                         napHours: napHours(for: night))
    }

    /// The `debtNights` nights ending with `night`, oldest first, with the running debt.
    public func debtSeries(through night: LocalDate) -> [SleepDebtNight] {
        var run = 0.0
        return (0..<config.debtNights).reversed().map { offset in
            let day = night.adding(days: -offset)
            let deficit = deficit(for: day)
            if let deficit { run = max(0, run + deficit) }
            return SleepDebtNight(night: day, sleptHours: slept[day], deficitHours: deficit, debtHours: run)
        }
    }

    /// ⅕ of the debt, at most `maximumPaybackHours`.
    public func payback(forDebt debt: Double) -> Double {
        min(config.maximumPaybackHours, max(0, debt) * config.debtPaybackFraction)
    }

    /// Nights until the debt after `night` is halved when every following night gets its full need
    /// (base, exertion, payback). nil without debt worth mentioning or when it takes longer than the window.
    public func nightsToHalveDebt(after night: LocalDate, minimumHours: Double = 0.25) -> Int? {
        let start = debt(after: night)
        guard start >= minimumHours else { return nil }
        var deficits: [LocalDate: Double] = [:]
        for offset in 0..<config.debtNights {
            let day = night.adding(days: -offset)
            if let value = deficit(for: day) { deficits[day] = value }
        }
        func simulatedDebt(after day: LocalDate) -> Double {
            var run = 0.0
            for offset in (0..<config.debtNights).reversed() {
                if let value = deficits[day.adding(days: -offset)] { run = max(0, run + value) }
            }
            return run
        }
        var current = start
        for step in 1...config.debtNights {
            let day = night.adding(days: step)
            // Sleeping the full need means sleeping `payback` more than required.
            deficits[day] = -payback(forDebt: current)
            current = simulatedDebt(after: day)
            if current <= start / 2 { return step }
        }
        return nil
    }
}

// MARK: Clock times

/// Clock times of a night on one axis: minutes since noon of the day before the wake-up day, so 23:30 is
/// 690 and 00:30 is 750 and medians across midnight work.
public enum SleepClock {
    public static func minutes(_ date: Date, night: LocalDate, timeZone: TimeZone) -> Double {
        date.timeIntervalSince(noon(before: night, timeZone: timeZone)) / 60
    }

    public static func date(minutes: Double, night: LocalDate, timeZone: TimeZone) -> Date {
        noon(before: night, timeZone: timeZone).addingTimeInterval(minutes * 60)
    }

    static func noon(before night: LocalDate, timeZone: TimeZone) -> Date {
        night.adding(days: -1).startDate(in: timeZone).addingTimeInterval(12 * 3600)
    }
}

public struct SleepTimes: Hashable, Sendable {
    public var night: LocalDate
    /// Minutes on the `SleepClock` axis.
    public var start: Double
    public var end: Double
}

/// Last night's sleep start and wake-up against the medians of the nights before.
public struct SleepRegularity: Hashable, Sendable {
    public var night: LocalDate
    public var start: Date
    public var end: Date
    public var startMinutes: Double
    public var endMinutes: Double
    public var medianStartMinutes: Double
    public var medianEndMinutes: Double
    /// The last `regularityNights` nights up to and including this one, oldest first, for the chart.
    public var history: [SleepTimes]

    /// Positive = later than usual.
    public var startDeltaMinutes: Double { startMinutes - medianStartMinutes }
    public var endDeltaMinutes: Double { endMinutes - medianEndMinutes }
}

public struct SleepRegularityCalculator: Sendable {
    public var config: SleepConfig
    public var timeZone: TimeZone

    public init(config: SleepConfig = .init(), timeZone: TimeZone = .current) {
        self.config = config
        self.timeZone = timeZone
    }

    func times(_ night: ResolvedNight) -> SleepTimes {
        SleepTimes(night: night.night,
                   start: SleepClock.minutes(night.recovery.sleepStart, night: night.night, timeZone: timeZone),
                   end: SleepClock.minutes(night.recovery.sleepEnd, night: night.night, timeZone: timeZone))
    }

    /// Medians of the `regularityNights` nights before `night` (not including it).
    public func usualTimes(before night: LocalDate, nights: [ResolvedNight]) -> (start: Double, end: Double)? {
        let window = night.adding(days: -config.regularityNights)...night.adding(days: -1)
        let previous = nights.filter { window.contains($0.night) }.map(times)
        guard previous.count >= config.minimumRegularityNights,
              let start = median(previous.map(\.start)), let end = median(previous.map(\.end)) else { return nil }
        return (start, end)
    }

    public func regularity(of night: LocalDate, nights: [ResolvedNight]) -> SleepRegularity? {
        guard let last = nights.first(where: { $0.night == night }), let usual = usualTimes(before: night, nights: nights) else { return nil }
        let window = night.adding(days: -(config.regularityNights - 1))...night
        let times = times(last)
        return SleepRegularity(
            night: night, start: last.recovery.sleepStart, end: last.recovery.sleepEnd,
            startMinutes: times.start, endMinutes: times.end, medianStartMinutes: usual.start, medianEndMinutes: usual.end,
            history: nights.filter { window.contains($0.night) }.sorted { $0.night < $1.night }.map(self.times)
        )
    }
}

// MARK: Bedtime

public struct BedtimePlan: Hashable, Sendable {
    /// The night being planned (keyed by its wake-up day).
    public var night: LocalDate
    /// What to recommend: the ideal bedtime, kept within `bedtimeShiftLimitMinutes` of the usual one.
    public var bedtime: Date
    /// Learned wake time − need − latency, without the limit.
    public var idealBedtime: Date
    /// Usual sleep start of the learned nights − latency; nil when they don't say.
    public var usualBedtime: Date?
    public var wake: Date
    public var need: SleepNeed
    public var latencyMinutes: Double
    /// Wake-up day is Saturday or Sunday.
    public var isWeekend: Bool
    /// Nights the wake time was learned from.
    public var learnedNights: Int

    /// The full need would mean going to bed earlier than the limit allows.
    public var isLimited: Bool { bedtime > idealBedtime.addingTimeInterval(60) }
    /// Sleep the recommended bedtime leaves until the wake time.
    public var plannedSleepHours: Double { wake.timeIntervalSince(bedtime) / 3600 - latencyMinutes / 60 }
}

/// Bedtime = learned wake time − need − typical time awake in bed, but never more than
/// `bedtimeShiftLimitMinutes` away from the usual bedtime: regular times matter more than one long night.
public struct BedtimeAdvisor: Sendable {
    public var config: SleepConfig
    public var timeZone: TimeZone

    public init(config: SleepConfig = .init(), timeZone: TimeZone = .current) {
        self.config = config
        self.timeZone = timeZone
    }

    public func isWeekend(_ day: LocalDate) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let weekday = calendar.component(.weekday, from: day.startDate(in: timeZone))
        return weekday == 1 || weekday == 7
    }

    /// `need` is the need of `night`; only nights before it are used.
    public func plan(for night: LocalDate, need: SleepNeed, nights: [ResolvedNight]) -> BedtimePlan? {
        let lookback = night.adding(days: -config.wakeTimeLookbackDays)
        let previous = nights.filter { $0.night < night && $0.night >= lookback }.sorted { $0.night > $1.night }
        let weekend = isWeekend(night)
        let sameKind = previous.filter { isWeekend($0.night) == weekend }.prefix(config.wakeTimeNights)
        let learned = sameKind.count >= config.minimumRegularityNights ? Array(sameKind) : Array(previous.prefix(config.wakeTimeNights))
        let wakeMinutes = learned.map { $0.recovery.sleepEnd.timeIntervalSince($0.night.startDate(in: timeZone)) / 60 }
        guard let wake = median(wakeMinutes) else { return nil }

        let latencies = previous.prefix(config.wakeTimeNights).compactMap { night -> Double? in
            guard let inBed = night.recovery.timeInBed, inBed > night.recovery.sleepDuration else { return nil }
            return (inBed - night.recovery.sleepDuration) / 60
        }
        let latency = median(latencies) ?? config.defaultLatencyMinutes
        let wakeDate = night.startDate(in: timeZone).addingTimeInterval(wake * 60)
        // Naps already taken today shorten what the night has to bring.
        let ideal = wakeDate.addingTimeInterval(-(need.remainingHours * 3600 + latency * 60))
        let usualStart = median(learned.map { SleepClock.minutes($0.recovery.sleepStart, night: $0.night, timeZone: timeZone) })
        let usual = usualStart.map { SleepClock.date(minutes: $0 - latency, night: night, timeZone: timeZone) }
        var bedtime = ideal
        if let usual {
            let limit = config.bedtimeShiftLimitMinutes * 60
            bedtime = min(max(ideal, usual.addingTimeInterval(-limit)), usual.addingTimeInterval(limit))
        }
        return BedtimePlan(night: night, bedtime: bedtime, idealBedtime: ideal, usualBedtime: usual, wake: wakeDate, need: need,
                           latencyMinutes: latency, isWeekend: weekend, learnedNights: learned.count)
    }
}

// MARK: Lowest heart rate of the night

public struct NightNadir: Hashable, Sendable, Codable {
    public var time: Date
    public var bpm: Double
    public var minutesAfterSleepStart: Double
    /// In the second half of the night.
    public var isLate: Bool

    public init(time: Date, bpm: Double, minutesAfterSleepStart: Double, isLate: Bool) {
        self.time = time
        self.bpm = bpm
        self.minutesAfterSleepStart = minutesAfterSleepStart
        self.isLate = isLate
    }
}

public struct HeartRatePoint: Hashable, Sendable {
    public var time: Date
    public var bpm: Double
}

/// When the heart rate came to rest: the lowest rolling mean (centred window) of the minutes inside the
/// sleep window. A single low sample can't win while its neighbours are higher.
public struct NightNadirFinder: Sendable {
    public var config: SleepConfig

    public init(config: SleepConfig = .init()) {
        self.config = config
    }

    /// Rolling means of the minutes inside the sleep window, oldest first.
    public func curve(_ minutes: [HeartRateMinute], sleepStart: Date, sleepEnd: Date) -> [HeartRatePoint] {
        let inside = minutes.filter { $0.start >= sleepStart && $0.start <= sleepEnd }.sorted { $0.start < $1.start }
        let half = config.nadirWindowMinutes * 30
        var lower = 0, upper = 0, sum = 0.0
        return inside.map { minute in
            while upper < inside.count, inside[upper].start.timeIntervalSince(minute.start) <= half {
                sum += inside[upper].bpm
                upper += 1
            }
            while minute.start.timeIntervalSince(inside[lower].start) > half {
                sum -= inside[lower].bpm
                lower += 1
            }
            return HeartRatePoint(time: minute.start, bpm: sum / Double(upper - lower))
        }
    }

    public func nadir(_ minutes: [HeartRateMinute], sleepStart: Date, sleepEnd: Date) -> NightNadir? {
        let points = curve(minutes, sleepStart: sleepStart, sleepEnd: sleepEnd)
        guard points.count >= 3, let lowest = points.min(by: { $0.bpm < $1.bpm }) else { return nil }
        let after = lowest.time.timeIntervalSince(sleepStart) / 60
        let duration = sleepEnd.timeIntervalSince(sleepStart) / 60
        return NightNadir(time: lowest.time, bpm: lowest.bpm, minutesAfterSleepStart: after, isLate: after > duration / 2)
    }
}
