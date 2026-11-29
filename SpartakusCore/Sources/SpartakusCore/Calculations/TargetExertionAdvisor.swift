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

public struct ExertionTarget: Hashable, Sendable {
    public var range: ClosedRange<Double>
    public var intent: TrainingIntent
    public var suggestion: TrainingSuggestion

    /// Whole points count, as the interface shows them: 45.9 reads 45 and is within a target that ends at 45.
    public func isExceeded(by exertion: Double) -> Bool {
        exertion.rounded(.down) > range.upperBound
    }
}

public struct TargetExertionAdvisor: Sendable {
    public var calculator: ExertionCalculator

    public init(calculator: ExertionCalculator) {
        self.calculator = calculator
    }

    public func target(recovery: RecoveryZone?, acwr: ACWRBand?, currentExertion: Double) -> ExertionTarget {
        var (range, intent): (ClosedRange<Double>, TrainingIntent) = switch recovery {
        case .green: (65...85, .push)
        case .yellow: (50...65, .maintain)
        case .red: (20...45, .recover)
        case nil: (40...55, .maintain)
        }

        switch acwr {
        case .high:
            range = recovery == .red ? 20...40 : 30...50
            intent = .recover
        case .caution:
            range = shifted(range, by: -10)
            if intent == .push { intent = .maintain }
        case .low where recovery == .green:
            range = shifted(range, by: 5)
        default:
            break
        }

        return ExertionTarget(range: range, intent: intent, suggestion: suggestion(range: range, intent: intent, current: currentExertion))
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

    private func shifted(_ range: ClosedRange<Double>, by delta: Double) -> ClosedRange<Double> {
        max(0, range.lowerBound + delta)...min(ExertionScale.maximum, range.upperBound + delta)
    }
}
