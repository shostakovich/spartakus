import OSLog
import SpartakusStore
import SwiftUI

@main
struct SpartakusApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    #else
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: AppModel

    init() {
        let demo = DemoMode.data
        let store = demo == nil ? Self.makeStore() : DemoMode.store()
        let model = demo.map { AppModel(store: store, settings: .demo($0), demo: $0) } ?? AppModel(store: store)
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
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, !DemoMode.isActive { BackgroundScheduler.schedule(historyPending: model.history != .complete) }
            if phase == .active { Task { await model.becameActive() } }
        }
        #if os(macOS)
        Settings {
            NavigationStack { SettingsView() }
                .fontDesign(.rounded)
                .tint(.brand)
                .showsProblems(of: model, in: .settings)
                .environment(model)
                .frame(minWidth: 520, minHeight: 560)
        }
        #endif
    }

    /// Everything imported can be imported again (Health, Oura, iCloud), so a damaged database is moved aside and
    /// replaced instead of crashing on every launch. What can't be imported again also lives in iCloud
    /// key-value storage.
    private static func makeStore() -> LocalStore {
        let url = URL.applicationSupportDirectory.appending(path: "spartakus.sqlite")
        do {
            return try LocalStore.open(at: url)
        } catch where !LocalStore.isDamaged(error) {
            // Anything else (the file still locked, say) passes; the data stays for the next launch.
            fatalError("Database could not be opened: \(error)")
        } catch {
            Logger(subsystem: "de.rocu.spartakus", category: "store").error("Database is damaged, starting fresh: \(error)")
            // What the app remembers about the database belongs to the one moved aside.
            for key in AppModel.databaseKeys {
                UserDefaults.standard.removeObject(forKey: key)
            }
            let backup = url.deletingLastPathComponent().appending(path: "broken-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
            for suffix in ["", "-shm", "-wal"] {
                let file = URL(filePath: url.path(percentEncoded: false) + suffix)
                try? FileManager.default.moveItem(at: file, to: backup.appending(path: file.lastPathComponent))
            }
            return try! LocalStore.open(at: url)
        }
    }
}
