import Foundation
import Observation
import SpartakusCore
#if canImport(UIKit)
import UIKit
#endif

enum DeviceRole: String, CaseIterable {
    /// Imports Apple Health and Oura and uploads day packages to iCloud.
    case source
    /// Downloads day packages from iCloud; imports nothing itself.
    case receiver

    @MainActor static var platformDefault: DeviceRole {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone ? .source : .receiver
        #else
        .receiver
        #endif
    }
}

@Observable
@MainActor
final class AppSettings {
    var metrics: MetricsSettings { didSet { persist() } }
    var ouraClientID: String { didSet { persist() } }
    /// Per device, never synced.
    var deviceRole: DeviceRole { didSet { persist() } }
    /// The day the user answered "Nein" to a resting HR jump; jumps that started before are not shown again.
    var dismissedJumpOn: LocalDate? { didSet { persist() } }

    let defaults: UserDefaults
    private let secretItem: KeychainItem?

    init(defaults: UserDefaults = .standard,
         secretItem: KeychainItem? = KeychainItem(service: "de.rocu.spartakus.oura", account: "clientSecret")) {
        self.defaults = defaults
        self.secretItem = secretItem
        metrics = defaults.data(forKey: "metrics").flatMap { try? JSONDecoder().decode(MetricsSettings.self, from: $0) } ?? MetricsSettings()
        ouraClientID = defaults.string(forKey: "ouraClientID") ?? ""
        deviceRole = defaults.string(forKey: "deviceRole").flatMap(DeviceRole.init(rawValue:)) ?? DeviceRole.platformDefault
        dismissedJumpOn = defaults.string(forKey: "dismissedJumpOn").flatMap(LocalDate.init(isoString:))
    }

    var ouraClientSecret: String {
        get { (try? secretItem?.read()).flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) } ?? "" }
        set {
            if newValue.isEmpty { try? secretItem?.delete() } else { try? secretItem?.write(Data(newValue.utf8)) }
        }
    }

    var ouraConfig: OuraOAuthConfig {
        OuraOAuthConfig(clientID: ouraClientID.trimmingCharacters(in: .whitespaces),
                        clientSecret: ouraClientSecret.isEmpty ? nil : ouraClientSecret)
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(metrics), forKey: "metrics")
        defaults.set(ouraClientID, forKey: "ouraClientID")
        defaults.set(deviceRole.rawValue, forKey: "deviceRole")
        defaults.set(dismissedJumpOn?.description, forKey: "dismissedJumpOn")
    }
}
