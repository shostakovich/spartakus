import Foundation

public protocol HTTPClient: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct HTTPStatusError: Error, Hashable, Sendable, CustomStringConvertible {
    public var status: Int
    public var body: String

    public var description: String { "HTTP \(status): \(body.prefix(200))" }
}

extension URLSession: HTTPClient {
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

enum ISODate {
    static func parse(_ string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string) ?? fractional.date(from: string)
    }

    /// Time zone from the offset suffix of an ISO 8601 timestamp, e.g. "+01:00" or "Z".
    static func timeZone(_ string: String) -> TimeZone? {
        if string.hasSuffix("Z") { return TimeZone(secondsFromGMT: 0) }
        guard string.count >= 6 else { return nil }
        let suffix = string.suffix(6)
        let sign: Int
        switch suffix.first {
        case "+": sign = 1
        case "-": sign = -1
        default: return nil
        }
        let parts = suffix.dropFirst().split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return TimeZone(secondsFromGMT: sign * (parts[0] * 3600 + parts[1] * 60))
    }

    static func string(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
