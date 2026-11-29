import Foundation

public struct OuraOAuthConfig: Codable, Sendable, Hashable {
    public static let authorizeURL = URL(string: "https://cloud.ouraring.com/oauth/authorize")!
    public static let tokenURL = URL(string: "https://api.ouraring.com/oauth/token")!
    public static let callbackScheme = "spartakus"

    public var clientID: String
    /// When set, the code flow with PKCE and refresh tokens is used; otherwise the client-side flow (30-day token, no refresh).
    public var clientSecret: String?
    public var redirectURI: String
    public var scopes: [String]

    public init(clientID: String, clientSecret: String? = nil, redirectURI: String = "spartakus://oauth/oura",
                scopes: [String] = ["daily", "heartrate", "workout", "spo2Daily"]) {
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.redirectURI = redirectURI
        self.scopes = scopes
    }

    public var usesCodeFlow: Bool { !(clientSecret ?? "").isEmpty }
}

public struct OuraToken: Codable, Sendable, Hashable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date

    public init(accessToken: String, refreshToken: String?, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    public func isValid(at date: Date, leeway: TimeInterval = 300) -> Bool {
        expiresAt.timeIntervalSince(date) > leeway
    }
}

public enum OuraAuthError: Error, Hashable, Sendable {
    case missingClientID
    case notConnected
    case reconnectRequired
    case stateMismatch
    case authorizationDenied(String)
    case malformedCallback
    case tokenRequestFailed(status: Int, body: String)
}

public protocol WebAuthenticating: Sendable {
    func authenticate(url: URL, callbackScheme: String) async throws -> URL
}

public protocol OuraTokenStoring: Sendable {
    func loadToken() throws -> OuraToken?
    func saveToken(_ token: OuraToken) throws
    func deleteToken() throws
}

public protocol PKCEHashing: Sendable {
    func sha256(_ data: Data) -> Data
}

public protocol RandomBytesGenerating: Sendable {
    func randomBytes(count: Int) -> Data
}

public struct SystemRandomBytes: RandomBytesGenerating {
    public init() {}
    public func randomBytes(count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }
}

public actor OuraAuthenticator: OuraTokenProviding {
    private let config: OuraOAuthConfig
    private let web: any WebAuthenticating
    private let store: any OuraTokenStoring
    private let http: any HTTPClient
    private let hasher: any PKCEHashing
    private let random: any RandomBytesGenerating
    private let now: @Sendable () -> Date
    private var refreshTask: Task<OuraToken, any Error>?

    public init(config: OuraOAuthConfig, web: any WebAuthenticating, store: any OuraTokenStoring, http: any HTTPClient,
                hasher: any PKCEHashing, random: any RandomBytesGenerating = SystemRandomBytes(),
                now: @escaping @Sendable () -> Date = Date.init) {
        self.config = config
        self.web = web
        self.store = store
        self.http = http
        self.hasher = hasher
        self.random = random
        self.now = now
    }

    public func connect() async throws {
        guard !config.clientID.isEmpty else { throw OuraAuthError.missingClientID }
        let state = base64URL(random.randomBytes(count: 16))
        let verifier = config.usesCodeFlow ? base64URL(random.randomBytes(count: 32)) : nil

        var components = URLComponents(url: OuraOAuthConfig.authorizeURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: config.usesCodeFlow ? "code" : "token"),
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "redirect_uri", value: config.redirectURI),
            URLQueryItem(name: "scope", value: config.scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
        ]
        if let verifier {
            components.queryItems! += [
                URLQueryItem(name: "code_challenge", value: base64URL(hasher.sha256(Data(verifier.utf8)))),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
            ]
        }

        let callback = try await web.authenticate(url: components.url!, callbackScheme: OuraOAuthConfig.callbackScheme)
        let parameters = Self.callbackParameters(callback)
        if let error = parameters["error"] { throw OuraAuthError.authorizationDenied(error) }
        guard parameters["state"] == state else { throw OuraAuthError.stateMismatch }

        let token: OuraToken
        if let verifier {
            guard let code = parameters["code"] else { throw OuraAuthError.malformedCallback }
            token = try await requestToken([
                "grant_type": "authorization_code", "code": code,
                "redirect_uri": config.redirectURI, "code_verifier": verifier,
            ])
        } else {
            guard let access = parameters["access_token"] else { throw OuraAuthError.malformedCallback }
            let expiresIn = parameters["expires_in"].flatMap(Double.init) ?? 2_592_000
            token = OuraToken(accessToken: access, refreshToken: nil, expiresAt: now().addingTimeInterval(expiresIn))
        }
        try store.saveToken(token)
    }

    public func disconnect() throws {
        refreshTask?.cancel()
        refreshTask = nil
        try store.deleteToken()
    }

    public func isConnected() -> Bool {
        (try? store.loadToken()).flatMap { $0 } != nil
    }

    public func tokenExpiry() -> Date? {
        (try? store.loadToken())??.expiresAt
    }

    public func accessToken() async throws -> String {
        guard let token = try store.loadToken() else { throw OuraAuthError.notConnected }
        if token.isValid(at: now()) { return token.accessToken }
        return try await refreshed(token).accessToken
    }

    public func tokenAfterUnauthorized() async throws -> String {
        guard let token = try store.loadToken() else { throw OuraAuthError.notConnected }
        return try await refreshed(token).accessToken
    }

    /// Refresh tokens are single-use, so concurrent callers share one in-flight refresh.
    private func refreshed(_ token: OuraToken) async throws -> OuraToken {
        if let refreshTask { return try await refreshTask.value }
        guard config.usesCodeFlow, let refreshToken = token.refreshToken else { throw OuraAuthError.reconnectRequired }
        let task = Task { try await self.performRefresh(refreshToken) }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func performRefresh(_ refreshToken: String) async throws -> OuraToken {
        let token = try await requestToken(["grant_type": "refresh_token", "refresh_token": refreshToken])
        try store.saveToken(token)
        return token
    }

    private struct TokenResponse: Decodable {
        var access_token: String
        var refresh_token: String?
        var expires_in: Double?
    }

    private func requestToken(_ parameters: [String: String]) async throws -> OuraToken {
        var body = parameters
        body["client_id"] = config.clientID
        body["client_secret"] = config.clientSecret
        var request = URLRequest(url: OuraOAuthConfig.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncode(body).utf8)

        let (data, response) = try await http.send(request)
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 400 || response.statusCode == 401 { try? store.deleteToken() }
            throw OuraAuthError.tokenRequestFailed(status: response.statusCode, body: String(decoding: data, as: UTF8.self))
        }
        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        return OuraToken(accessToken: decoded.access_token, refreshToken: decoded.refresh_token,
                         expiresAt: now().addingTimeInterval(decoded.expires_in ?? 86_400))
    }

    static func callbackParameters(_ url: URL) -> [String: String] {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var items = components?.queryItems ?? []
        if let fragment = components?.fragment {
            var fragmentComponents = URLComponents()
            fragmentComponents.query = fragment
            items += fragmentComponents.queryItems ?? []
        }
        return Dictionary(items.compactMap { item in item.value.map { (item.name, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    static func formEncode(_ parameters: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return parameters.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)" }
            .joined(separator: "&")
    }

    private func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
