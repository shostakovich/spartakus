import Foundation

public enum TrainingIntent: String, Sendable, Codable {
    case push
    case maintain
    case recover
}

public enum TrainingSuggestion: Hashable, Sendable {
    case zoneSession(minutes: Int, zone: Int)
    case activeRecovery(minutes: Int)
    case rest
    case targetReached
}

/// What the user is after for now (Kurs): it scales the target and the weekly load target (DECISIONS.md, 12).
public enum Course: String, Codable, Sendable, CaseIterable {
    case build
    case maintain
    case pause

    /// Of the usual effort.
    public var factor: Double {
        switch self {
        case .build: 1.1
        case .maintain: 1
        case .pause: 0.5
        }
    }

    var intent: TrainingIntent {
        switch self {
        case .build: .push
        case .maintain: .maintain
        case .pause: .recover
        }
    }
}

public struct ExertionTarget: Hashable, Sendable {
    public var range: ClosedRange<Double>
    public var intent: TrainingIntent
    public var suggestion: TrainingSuggestion
    /// The Beanspruchung of the fitness, nil while the history is too short and the fixed ranges count.
    public var usualExertion: Double?

    /// Whole points count, as the interface shows them: 45.9 reads 45 and is within a target that ends at 45.
    public func isExceeded(by exertion: Double) -> Bool {
        exertion.rounded(.down) > range.upperBound
    }
}

/// The target of a day: the fitness in effort, scaled by the Tagesform against the usual one and by the course,
/// then converted into Beanspruchung (DECISIONS.md, 12).
public struct TargetExertionAdvisor: Sendable {
    public var calculator: ExertionCalculator
    /// Points on either side of the middle.
    public static let halfWidth = 7.0
    /// The usual Tagesform while there are too few scored days for a median of their own.
    public static let defaultUsualRecovery = 85.0
    /// A day's share of the smallest weekly load target, so a small fitness never gives a target that starts at 0.
    public static let minimumFitness = WeeklyLoadGoal.minimumLoad / 7

    public init(calculator: ExertionCalculator) {
        self.calculator = calculator
    }

    /// `recovery` and `usualRecovery` are Tagesform values; `fitness` is yesterday's CTL in effort, nil while the
    /// load history is shorter than the ACWR needs.
    public func target(recovery: Double?, usualRecovery: Double?, fitness: Double?, acwr: ACWRBand?,
                       course: Course = .maintain, currentExertion: Double) -> ExertionTarget {
        let zone = recovery.map(RecoveryZone.init(score:))
        var courseFactor = course.factor
        var intent = course.intent
        if zone == .red { intent = .recover }
        if acwr == .high {
            courseFactor = min(courseFactor, Course.pause.factor)
            intent = .recover
        }

        let scale = calculator.scale
        let middle: Double, halfWidth: Double, usual: Double?
        if let fitness {
            let form = recovery.map { Self.formFactor($0 - (usualRecovery ?? Self.defaultUsualRecovery)) } ?? 1
            middle = scale.exertion(fromTRIMP: max(fitness, Self.minimumFitness) * form * courseFactor)
            halfWidth = Self.halfWidth
            usual = scale.exertion(fromTRIMP: fitness)
        } else {
            // Too little history: the fixed ranges of decision 11, scaled by the course.
            let fixed: ClosedRange<Double> = switch zone {
            case .green: 65...85
            case .yellow: 50...65
            case .red: 20...45
            case nil: 40...55
            }
            let fixedMiddle = (fixed.lowerBound + fixed.upperBound) / 2
            middle = scale.exertion(fromTRIMP: scale.trimp(forExertion: fixedMiddle) * courseFactor)
            halfWidth = (fixed.upperBound - fixed.lowerBound) / 2
            usual = nil
        }
        let range = Self.range(middle: middle, halfWidth: halfWidth)
        return ExertionTarget(range: range, intent: intent, suggestion: suggestion(range: range, intent: intent, current: currentExertion),
                              usualExertion: usual)
    }

    /// +1 % per point above the usual Tagesform up to ×1.3, −2 % per point below down to ×0.3.
    public static func formFactor(_ difference: Double) -> Double {
        difference >= 0 ? min(1.3, 1 + 0.01 * difference) : max(0.3, 1 + 0.02 * difference)
    }

    /// Whole points, as the interface shows them, within the scale.
    static func range(middle: Double, halfWidth: Double) -> ClosedRange<Double> {
        let lower = max(0, (middle - halfWidth).rounded())
        let upper = min(ExertionScale.maximum, max(lower, (middle + halfWidth).rounded()))
        return lower...upper
    }

    private func suggestion(range: ClosedRange<Double>, intent: TrainingIntent, current: Double) -> TrainingSuggestion {
        if intent == .recover {
            return current >= range.lowerBound ? .rest : .activeRecovery(minutes: 30)
        }
        let goal = (range.lowerBound + range.upperBound) / 2
        let scale = calculator.scale
        let remaining = scale.trimp(forExertion: goal) - scale.trimp(forExertion: current)
        guard remaining > 0, current < range.lowerBound else { return .targetReached }

        for zone in [2, 3] {
            let minutes = remaining / trimpPerMinute(inZone: zone)
            if minutes <= 120 || zone == 3 {
                return .zoneSession(minutes: max(10, Int((minutes / 5).rounded()) * 5), zone: zone)
            }
        }
        return .targetReached
    }

    private func trimpPerMinute(inZone zone: Int) -> Double {
        let range = HeartRateZones(maxHeartRate: calculator.bounds.max).range(of: zone)
        return max(0.01, calculator.trimpPerMinute(bpm: (range.lowerBound + range.upperBound) / 2))
    }
}
