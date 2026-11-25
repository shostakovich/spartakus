import Foundation
import Observation
import StrainCore

@Observable
@MainActor
final class AppSettings {
    var metrics: MetricsSettings { didSet { persist() } }
    var ouraClientID: String { didSet { persist() } }

    private let defaults: UserDefaults
    private let secretItem = KeychainItem(service: "de.rocu.spartakus.oura", account: "clientSecret")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        metrics = defaults.data(forKey: "metrics").flatMap { try? JSONDecoder().decode(MetricsSettings.self, from: $0) } ?? MetricsSettings()
        ouraClientID = defaults.string(forKey: "ouraClientID") ?? ""
    }

    var ouraClientSecret: String {
        get { (try? secretItem.read()).flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) } ?? "" }
        set {
            if newValue.isEmpty { try? secretItem.delete() } else { try? secretItem.write(Data(newValue.utf8)) }
        }
    }

    var ouraConfig: OuraOAuthConfig {
        OuraOAuthConfig(clientID: ouraClientID.trimmingCharacters(in: .whitespaces),
                        clientSecret: ouraClientSecret.isEmpty ? nil : ouraClientSecret)
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(metrics), forKey: "metrics")
        defaults.set(ouraClientID, forKey: "ouraClientID")
    }
}
