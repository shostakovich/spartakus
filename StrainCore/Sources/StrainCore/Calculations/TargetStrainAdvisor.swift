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

public struct StrainTarget: Hashable, Sendable {
    public var range: ClosedRange<Double>
    public var intent: TrainingIntent
    public var suggestion: TrainingSuggestion
}

public struct TargetStrainAdvisor: Sendable {
    public var calculator: StrainCalculator

    public init(calculator: StrainCalculator) {
        self.calculator = calculator
    }

    public func target(recovery: RecoveryZone?, acwr: ACWRBand?, currentStrain: Double) -> StrainTarget {
        var (range, intent): (ClosedRange<Double>, TrainingIntent) = switch recovery {
        case .green: (14...18, .push)
        case .yellow: (10...14, .maintain)
        case .red: (4...9, .recover)
        case nil: (8...12, .maintain)
        }

        switch acwr {
        case .high:
            range = recovery == .red ? 4...8 : 6...10
            intent = .recover
        case .caution:
            range = shifted(range, by: -2)
            if intent == .push { intent = .maintain }
        case .low where recovery == .green:
            range = shifted(range, by: 1)
        default:
            break
        }

        return StrainTarget(range: range, intent: intent, suggestion: suggestion(range: range, intent: intent, current: currentStrain))
    }

    private func suggestion(range: ClosedRange<Double>, intent: TrainingIntent, current: Double) -> TrainingSuggestion {
        if intent == .recover {
            return current >= range.lowerBound ? .rest : .activeRecovery(minutes: 30)
        }
        let goal = (range.lowerBound + range.upperBound) / 2
        let scale = calculator.scale
        let remaining = scale.trimp(forStrain: goal) - scale.trimp(forStrain: current)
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
        max(0, range.lowerBound + delta)...min(StrainScale.maximum, range.upperBound + delta)
    }
}
