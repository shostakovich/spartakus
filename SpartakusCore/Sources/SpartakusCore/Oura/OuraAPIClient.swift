import Foundation

public protocol OuraTokenProviding: Sendable {
    func accessToken() async throws -> String
    /// Called after a 401; returns a fresh token or throws if the user must reconnect.
    func tokenAfterUnauthorized() async throws -> String
}

public protocol OuraFetching: Sendable {
    func sleep(from: LocalDate, to: LocalDate) async throws -> [OuraSleep]
    func dailyReadiness(from: LocalDate, to: LocalDate) async throws -> [OuraDailyReadiness]
    /// Needs the `spo2Daily` scope; tokens from before it was requested get a 401, which must not cost a refresh.
    func dailySpO2(from: LocalDate, to: LocalDate) async throws -> [OuraDailySpO2]
    func workouts(from: LocalDate, to: LocalDate) async throws -> [OuraWorkout]
    func dailyActivity(from: LocalDate, to: LocalDate) async throws -> [OuraDailyActivity]
    func heartRate(from: Date, to: Date) async throws -> [OuraHeartRate]
}

public struct OuraAPIClient: OuraFetching {
    public static let baseURL = URL(string: "https://api.ouraring.com/v2/usercollection/")!

    private let http: any HTTPClient
    private let tokens: any OuraTokenProviding
    private let userAgent: String

    public init(http: any HTTPClient, tokens: any OuraTokenProviding, userAgent: String = "Spartakus/1.0") {
        self.http = http
        self.tokens = tokens
        self.userAgent = userAgent
    }

    public func sleep(from: LocalDate, to: LocalDate) async throws -> [OuraSleep] {
        try await collect("sleep", dateRange(from, to))
    }

    public func dailyReadiness(from: LocalDate, to: LocalDate) async throws -> [OuraDailyReadiness] {
        try await collect("daily_readiness", dateRange(from, to))
    }

    public func dailySpO2(from: LocalDate, to: LocalDate) async throws -> [OuraDailySpO2] {
        try await collect("daily_spo2", dateRange(from, to), retryOnUnauthorized: false)
    }

    public func workouts(from: LocalDate, to: LocalDate) async throws -> [OuraWorkout] {
        try await collect("workout", dateRange(from, to))
    }

    public func dailyActivity(from: LocalDate, to: LocalDate) async throws -> [OuraDailyActivity] {
        try await collect("daily_activity", dateRange(from, to))
    }

    public func heartRate(from: Date, to: Date) async throws -> [OuraHeartRate] {
        try await collect("heartrate", [
            URLQueryItem(name: "start_datetime", value: ISODate.string(from)),
            URLQueryItem(name: "end_datetime", value: ISODate.string(to)),
        ])
    }

    private func dateRange(_ from: LocalDate, _ to: LocalDate) -> [URLQueryItem] {
        [URLQueryItem(name: "start_date", value: from.description), URLQueryItem(name: "end_date", value: to.description)]
    }

    private func collect<Item: Decodable>(_ path: String, _ query: [URLQueryItem], retryOnUnauthorized: Bool = true) async throws -> [Item] {
        var items: [Item] = []
        var nextToken: String?
        repeat {
            var components = URLComponents(url: Self.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
            components.queryItems = query + (nextToken.map { [URLQueryItem(name: "next_token", value: $0)] } ?? [])
            let page: OuraPage<Item> = try await get(components.url!, retryOnUnauthorized: retryOnUnauthorized)
            items += page.data
            nextToken = page.nextToken
        } while nextToken != nil
        return items
    }

    private func get<T: Decodable>(_ url: URL, retryOnUnauthorized: Bool) async throws -> T {
        var (data, response) = try await http.send(request(url, token: try await tokens.accessToken()))
        if response.statusCode == 401, retryOnUnauthorized {
            (data, response) = try await http.send(request(url, token: try await tokens.tokenAfterUnauthorized()))
        }
        guard (200..<300).contains(response.statusCode) else {
            throw HTTPStatusError(status: response.statusCode, body: String(decoding: data, as: UTF8.self))
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    private func request(_ url: URL, token: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}
