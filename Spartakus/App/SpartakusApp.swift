import OSLog
import SwiftData
import SwiftUI

@main
struct SpartakusApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    #else
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    #endif
    @Environment(\.scenePhase) private var scenePhase
    private let container: ModelContainer
    @State private var model: AppModel

    init() {
        let demo = DemoMode.data
        let container = demo == nil ? Self.makeContainer() : DemoMode.container()
        self.container = container
        let model = demo.map { AppModel(container: container, settings: .demo($0), demo: $0) } ?? AppModel(container: container)
        _model = State(initialValue: model)
        PushRouter.model = model
        Brand.applyAppearance()
        // Background launches (HealthKit delivery, background tasks) may never show a window, so the
        // handlers are registered here and not in the view's task.
        BackgroundScheduler.register(model: model)
        Task { await model.prepare() }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.start() }
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, !DemoMode.isActive { BackgroundScheduler.schedule(historyPending: model.history != .complete) }
        }
        #if os(macOS)
        Settings {
            NavigationStack { SettingsView() }
                .fontDesign(.rounded)
                .tint(.brand)
                .showsProblems(of: model, in: .settings)
                .environment(model)
                .modelContainer(container)
                .frame(minWidth: 520, minHeight: 560)
        }
        #endif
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
