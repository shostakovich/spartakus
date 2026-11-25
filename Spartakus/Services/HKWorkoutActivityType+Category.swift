import HealthKit
import StrainCore

extension HKWorkoutActivityType {
    var category: ActivityCategory {
        switch self {
        case .running, .trackAndField: .running
        case .cycling, .handCycling: .cycling
        case .walking, .wheelchairWalkPace, .wheelchairRunPace: .walking
        case .hiking, .climbing: .hiking
        case .swimming, .waterFitness, .swimBikeRun: .swimming
        case .rowing, .paddleSports, .sailing, .surfingSports: .rowing
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining, .crossTraining: .strength
        case .highIntensityIntervalTraining, .elliptical, .stairClimbing, .stairs, .stepTraining, .mixedCardio,
             .jumpRope, .kickboxing, .boxing, .martialArts, .cardioDance, .socialDance, .dance: .cardio
        case .yoga, .pilates, .flexibility, .mindAndBody, .taiChi, .barre, .cooldown, .preparationAndRecovery: .mobility
        case .soccer, .americanFootball, .australianFootball, .basketball, .volleyball, .hockey, .handball,
             .rugby, .baseball, .softball, .cricket, .lacrosse, .discSports: .teamSport
        case .tennis, .badminton, .squash, .tableTennis, .racquetball, .pickleball: .racketSport
        case .snowSports, .downhillSkiing, .crossCountrySkiing, .snowboarding, .skatingSports: .winterSport
        default: .other
        }
    }

    var name: String {
        switch self {
        case .running: "Laufen"
        case .cycling: "Radfahren"
        case .walking: "Gehen"
        case .hiking: "Wandern"
        case .swimming: "Schwimmen"
        case .rowing: "Rudern"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Krafttraining"
        case .coreTraining: "Core-Training"
        case .highIntensityIntervalTraining: "HIIT"
        case .elliptical: "Crosstrainer"
        case .yoga: "Yoga"
        case .pilates: "Pilates"
        case .soccer: "Fußball"
        case .tennis: "Tennis"
        case .downhillSkiing: "Ski alpin"
        case .crossCountrySkiing: "Langlauf"
        case .stairClimbing, .stairs: "Treppensteigen"
        case .mixedCardio: "Cardio"
        case .cooldown: "Cool-down"
        default: "Workout"
        }
    }
}
