import AuthenticationServices
import CryptoKit
import Foundation
import Security
import SpartakusCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct CryptoKitHasher: PKCEHashing {
    func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
}

struct KeychainItem: Sendable {
    let service: String
    let account: String

    private func query(dataProtection: Bool) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: dataProtection,
        ]
    }

    func read() throws -> Data? {
        try withFallback { dataProtection in
            var query = query(dataProtection: dataProtection)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return (errSecSuccess, nil) }
            return (status, result as? Data)
        }
    }

    func write(_ data: Data) throws {
        try withFallback { dataProtection in
            let query = query(dataProtection: dataProtection)
            let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard status == errSecItemNotFound else { return (status, ()) }
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return (SecItemAdd(item as CFDictionary, nil), ())
        }
    }

    func delete() throws {
        try withFallback { dataProtection in
            let status = SecItemDelete(query(dataProtection: dataProtection) as CFDictionary)
            return (status == errSecItemNotFound ? errSecSuccess : status, ())
        }
    }

    /// Builds without a provisioning profile (ad-hoc signed Mac installs) may not use the data protection
    /// keychain; they fall back to the login keychain.
    private func withFallback<T>(_ operation: (Bool) -> (OSStatus, T)) throws -> T {
        var (status, value) = operation(true)
        #if os(macOS)
        if status == errSecMissingEntitlement { (status, value) = operation(false) }
        #endif
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return value
    }
}

struct KeychainError: Error, CustomStringConvertible {
    let status: OSStatus
    var description: String { "Keychain-Fehler \(status)" }
}

struct KeychainTokenStore: OuraTokenStoring {
    let item = KeychainItem(service: "de.rocu.spartakus.oura", account: "token")

    func loadToken() throws -> OuraToken? {
        try item.read().map { try JSONDecoder().decode(OuraToken.self, from: $0) }
    }

    func saveToken(_ token: OuraToken) throws {
        try item.write(JSONEncoder().encode(token))
    }

    func deleteToken() throws {
        try item.delete()
    }
}

final class SystemWebAuthenticator: NSObject, WebAuthenticating, ASWebAuthenticationPresentationContextProviding, @unchecked Sendable {
    @MainActor private var session: ASWebAuthenticationSession?

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            // AuthenticationServices calls this on a background queue, so it must not inherit main-actor isolation.
            let completion: @Sendable (URL?, (any Error)?) -> Void = { callback, error in
                Task { @MainActor in self.session = nil }
                if let callback {
                    once.resume(with: .success(callback))
                } else {
                    once.resume(with: .failure(error ?? ASWebAuthenticationSessionError(.canceledLogin)))
                }
            }
            Task { @MainActor in
                let session = ASWebAuthenticationSession(url: url, callback: .customScheme(callbackScheme), completionHandler: completion)
                session.presentationContextProvider = self
                self.session = session
                if !session.start() {
                    self.session = nil
                    once.resume(with: .failure(ASWebAuthenticationSessionError(.presentationContextInvalid)))
                }
            }
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if Thread.isMainThread {
            return MainActor.assumeIsolated { Self.keyWindow() }
        }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { Self.keyWindow() } }
    }

    @MainActor private static func keyWindow() -> ASPresentationAnchor {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first.map { UIWindow(windowScene: $0) } ?? ASPresentationAnchor()
        #else
        return NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first ?? ASPresentationAnchor()
        #endif
    }
}

private final class ResumeOnce: @unchecked Sendable {
    private var continuation: CheckedContinuation<URL, any Error>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<URL, any Error>) {
        self.continuation = continuation
    }

    func resume(with result: Result<URL, any Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}
