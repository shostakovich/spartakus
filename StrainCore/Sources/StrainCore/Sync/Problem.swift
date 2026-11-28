import Foundation

/// A failure in a form the interface can put into words: its kind, and the raw text for the details.
public struct Problem: Hashable, Sendable {
    public enum Kind: Hashable, Sendable, CaseIterable {
        case offline
        /// No iCloud account on the device.
        case iCloudAccount
        case iCloud
        /// Access to Apple Health is denied or not asked for yet.
        case healthAccess
        case health
        /// The Oura client ID is missing.
        case ouraSetup
        case ouraReconnect
        case ouraDenied
        case oura
        /// A day package written by a newer version of the app.
        case newerVersion
        case unknown
    }

    public var kind: Kind
    public var detail: String

    public init(kind: Kind, detail: String) {
        self.kind = kind
        self.detail = detail
    }

    public init(_ error: any Error) {
        self.init(kind: Self.kind(of: error), detail: String(describing: error))
    }

    private static func kind(of error: any Error) -> Kind {
        switch error {
        case let error as OuraAuthError:
            switch error {
            case .missingClientID: return .ouraSetup
            case .notConnected, .reconnectRequired: return .ouraReconnect
            case .authorizationDenied: return .ouraDenied
            case .stateMismatch, .malformedCallback, .tokenRequestFailed: return .oura
            }
        case DayPackageCodec.Error.unsupportedVersion:
            return .newerVersion
        default:
            break
        }
        let error = error as NSError
        switch (error.domain, error.code) {
        case (NSURLErrorDomain, let code) where offlineCodes.contains(code): return .offline
        // CKError.Code: networkUnavailable 3, networkFailure 4, notAuthenticated 9.
        case ("CKErrorDomain", 3), ("CKErrorDomain", 4): return .offline
        case ("CKErrorDomain", 9): return .iCloudAccount
        case ("CKErrorDomain", _): return .iCloud
        // HKError.Code: errorAuthorizationDenied 4, errorAuthorizationNotDetermined 5.
        case ("com.apple.healthkit", 4), ("com.apple.healthkit", 5): return .healthAccess
        case ("com.apple.healthkit", _): return .health
        default: return .unknown
        }
    }

    private static let offlineCodes: Set<Int> = [
        NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut, NSURLErrorCannotFindHost,
        NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed, NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed,
    ]
}
