import Foundation
import SwiftData
import StrainCore

/// `--demo` on the command line: invented data in a store in memory. Nothing is read from or written to
/// Health, Oura, iCloud, the Keychain or the real settings.
enum DemoMode {
    static let data: DemoData? = ProcessInfo.processInfo.arguments.contains("--demo") ? DemoData() : nil
    static var isActive: Bool { data != nil }

    static func container() -> ModelContainer {
        let schema = SwiftData.Schema(PersistenceModels.models)
        return try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }
}

extension AppSettings {
    /// Start empty on every launch and are never synced.
    static func demo(_ data: DemoData) -> AppSettings {
        let suite = "de.rocu.spartakus.demo"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!, secretItem: nil)
        settings.metrics = data.settings
        settings.deviceRole = .receiver
        return settings
    }
}
