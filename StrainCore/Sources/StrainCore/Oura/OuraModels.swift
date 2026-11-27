import Foundation

struct OuraPage<Item: Decodable>: Decodable {
    var data: [Item]
    var nextToken: String?
}

public struct OuraSample: Codable, Sendable, Hashable {
    public var interval: Double?
    public var items: [Double?]?
    public var timestamp: String?
}

public struct OuraSleepReadiness: Codable, Sendable, Hashable {
    public var temperatureDeviation: Double?
}

public struct OuraSleep: Codable, Sendable, Hashable {
    public var id: String
    public var day: String
    public var bedtimeStart: String
    public var bedtimeEnd: String
    public var type: String?
    public var totalSleepDuration: Double?
    public var timeInBed: Double?
    public var averageHrv: Double?
    public var averageHeartRate: Double?
    public var lowestHeartRate: Double?
    public var averageBreath: Double?
    public var hrv: OuraSample?
    public var readiness: OuraSleepReadiness?
}

public struct OuraDailyReadiness: Codable, Sendable, Hashable {
    public var id: String
    public var day: String
    public var score: Double?
    public var temperatureDeviation: Double?
}

public struct OuraDailySpO2: Codable, Sendable, Hashable {
    public struct Percentage: Codable, Sendable, Hashable {
        public var average: Double?
    }

    public var id: String
    public var day: String
    public var spo2Percentage: Percentage?
}

public struct OuraWorkout: Codable, Sendable, Hashable {
    public var id: String
    public var activity: String
    public var calories: Double?
    public var day: String?
    public var distance: Double?
    public var startDatetime: String
    public var endDatetime: String
    public var intensity: String?
    public var label: String?
    public var source: String?
}

public struct OuraDailyActivity: Codable, Sendable, Hashable {
    public var id: String
    public var day: String
    public var activeCalories: Double?
    public var steps: Int?
}

public struct OuraHeartRate: Codable, Sendable, Hashable {
    public var bpm: Double
    public var source: String?
    public var timestamp: String
}
