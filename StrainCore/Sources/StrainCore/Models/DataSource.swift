import Foundation

public enum DataSource: String, Codable, Sendable, CaseIterable, Hashable {
    case garminAPI
    case appleWatch
    case garminViaHealthKit
    case whoopViaHealthKit
    case ouraAPI
    case ouraViaHealthKit
    case otherHealthKit

    public var isHealthKit: Bool {
        switch self {
        case .appleWatch, .garminViaHealthKit, .whoopViaHealthKit, .ouraViaHealthKit, .otherHealthKit: true
        case .garminAPI, .ouraAPI: false
        }
    }
}

public struct SourceRef: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public var source: DataSource
    public var recordID: String

    public init(source: DataSource, recordID: String) {
        self.source = source
        self.recordID = recordID
    }

    public var description: String { "\(source.rawValue):\(recordID)" }

    public init?(string: String) {
        guard let separator = string.firstIndex(of: ":"),
              let source = DataSource(rawValue: String(string[..<separator])) else { return nil }
        self.init(source: source, recordID: String(string[string.index(after: separator)...]))
    }

    public static func < (lhs: SourceRef, rhs: SourceRef) -> Bool {
        lhs.description < rhs.description
    }
}

public struct SourcePriority: Codable, Sendable, Hashable {
    public var order: [DataSource]

    public init(_ order: [DataSource]) {
        var seen = Set<DataSource>()
        self.order = (order + DataSource.allCases).filter { seen.insert($0).inserted }
    }

    /// Sources added after the list was saved are appended at the end.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decode([String].self, forKey: .order)
        self.init(raw.compactMap(DataSource.init(rawValue:)))
    }

    private enum CodingKeys: String, CodingKey {
        case order
    }

    public static let defaultWorkouts = SourcePriority([
        .garminAPI, .appleWatch, .garminViaHealthKit, .whoopViaHealthKit, .ouraAPI, .ouraViaHealthKit, .otherHealthKit,
    ])

    public static let defaultNightly = SourcePriority([
        .ouraAPI, .ouraViaHealthKit, .whoopViaHealthKit, .appleWatch, .garminAPI, .garminViaHealthKit, .otherHealthKit,
    ])

    public func rank(of source: DataSource) -> Int {
        order.firstIndex(of: source) ?? order.count
    }
}
