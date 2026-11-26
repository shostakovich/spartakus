import OSLog
import SwiftData
import SwiftUI

@main
struct SpartakusApp: App {
    private let container: ModelContainer
    @State private var model: AppModel

    init() {
        let container = Self.makeContainer()
        self.container = container
        _model = State(initialValue: AppModel(container: container))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.start() }
        }
        .modelContainer(container)
    }

    /// Everything in the store can be re-imported (Health, Oura, iCloud), so a store that can't be opened is
    /// moved aside and replaced instead of crashing on every launch.
    private static func makeContainer() -> ModelContainer {
        let schema = SwiftData.Schema(PersistenceModels.models)
        let storeURL = URL.applicationSupportDirectory.appending(path: "default.store")
        // Local only: iCloud sync goes through day packages, not SwiftData's own CloudKit mirroring,
        // which would otherwise switch on automatically because the app has the CloudKit entitlement.
        let configuration = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: configuration)
        } catch {
            Logger(subsystem: "de.rocu.spartakus", category: "store").error("Store could not be opened, starting fresh: \(error)")
            let backup = storeURL.deletingLastPathComponent().appending(path: "broken-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
            for suffix in ["", "-shm", "-wal"] {
                let file = URL(filePath: storeURL.path() + suffix)
                try? FileManager.default.moveItem(at: file, to: backup.appending(path: file.lastPathComponent))
            }
            return try! ModelContainer(for: schema, configurations: configuration)
        }
    }
}
