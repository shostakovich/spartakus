import HealthKit
import SpartakusCore

extension HKWorkoutActivityType {
    var activityType: ActivityType {
        switch self {
        case .running: .running
        case .trackAndField: .trackAndField
        case .cycling: .cycling
        case .handCycling: .handCycling
        case .walking: .walking
        case .wheelchairWalkPace: .wheelchairWalkPace
        case .wheelchairRunPace: .wheelchairRunPace
        case .hiking: .hiking
        case .climbing: .climbing
        case .swimming: .swimming
        case .waterFitness: .waterFitness
        case .swimBikeRun: .swimBikeRun
        case .rowing: .rowing
        case .paddleSports: .paddleSports
        case .sailing: .sailing
        case .surfingSports: .surfingSports
        case .traditionalStrengthTraining: .traditionalStrengthTraining
        case .functionalStrengthTraining: .functionalStrengthTraining
        case .coreTraining: .coreTraining
        case .crossTraining: .crossTraining
        case .highIntensityIntervalTraining: .highIntensityIntervalTraining
        case .elliptical: .elliptical
        case .stairClimbing: .stairClimbing
        case .stairs: .stairs
        case .stepTraining: .stepTraining
        case .mixedCardio: .mixedCardio
        case .jumpRope: .jumpRope
        case .kickboxing: .kickboxing
        case .boxing: .boxing
        case .martialArts: .martialArts
        case .cardioDance: .cardioDance
        case .socialDance, .dance: .socialDance
        case .yoga: .yoga
        case .pilates: .pilates
        case .flexibility: .flexibility
        case .mindAndBody: .mindAndBody
        case .taiChi: .taiChi
        case .barre: .barre
        case .cooldown: .cooldown
        case .preparationAndRecovery: .preparationAndRecovery
        case .soccer: .soccer
        case .americanFootball: .americanFootball
        case .australianFootball: .australianFootball
        case .basketball: .basketball
        case .volleyball: .volleyball
        case .hockey: .hockey
        case .handball: .handball
        case .rugby: .rugby
        case .baseball: .baseball
        case .softball: .softball
        case .cricket: .cricket
        case .lacrosse: .lacrosse
        case .discSports: .discSports
        case .tennis: .tennis
        case .badminton: .badminton
        case .squash: .squash
        case .tableTennis: .tableTennis
        case .racquetball: .racquetball
        case .pickleball: .pickleball
        case .snowSports: .snowSports
        case .downhillSkiing: .downhillSkiing
        case .crossCountrySkiing: .crossCountrySkiing
        case .snowboarding: .snowboarding
        case .skatingSports: .skatingSports
        case .archery: .archery
        case .bowling: .bowling
        case .curling: .curling
        case .equestrianSports: .equestrianSports
        case .fencing: .fencing
        case .fishing: .fishing
        case .golf: .golf
        case .gymnastics: .gymnastics
        case .hunting: .hunting
        case .play: .play
        case .waterPolo: .waterPolo
        case .waterSports: .waterSports
        case .wrestling: .wrestling
        case .fitnessGaming: .fitnessGaming
        case .underwaterDiving: .underwaterDiving
        case .transition: .transition
        default: .workout
        }
    }
}
