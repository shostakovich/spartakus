import Foundation
import OSLog
#if os(iOS)
import BackgroundTasks
import UIKit
#endif

enum AppState {
    /// No screen to refresh: launched or left in the background. Always false on the Mac.
    @MainActor static var isInBackground: Bool {
        #if os(iOS)
        UIApplication.shared.applicationState == .background
        #else
        false
        #endif
    }

    /// False while the iPhone is locked: Health can't be read then. Always true on the Mac.
    @MainActor static var isProtectedDataAvailable: Bool {
        #if os(iOS)
        UIApplication.shared.isProtectedDataAvailable
        #else
        true
        #endif
    }
}

/// Keeps a sync running for the ~30 s iOS grants when the app leaves the foreground mid-sync.
enum BackgroundTime {
    @MainActor
    static func extend(_ name: String, _ work: @MainActor () async -> Void) async {
        #if os(iOS)
        let id = UIApplication.shared.beginBackgroundTask(withName: name)
        defer { if id != .invalid { UIApplication.shared.endBackgroundTask(id) } }
        #endif
        await work()
    }
}

/// iOS background tasks: a short refresh for the regular sync, and a long processing task (on power,
/// with network, usually at night) for the history backfill and the big first upload.
/// The identifiers are listed under `BGTaskSchedulerPermittedIdentifiers` in Config/Spartakus-Info.plist.
enum BackgroundScheduler {
    static let refreshID = "de.rocu.spartakus.refresh"
    static let historyID = "de.rocu.spartakus.history"
    private static let log = Logger(subsystem: "de.rocu.spartakus", category: "background")

    /// Must run before the app finishes launching.
    @MainActor
    static func register(model: AppModel) {
        #if os(iOS)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshID, using: .main) { task in
            run(task, model: model) { await model.backgroundSync(reason: "refresh"); return true }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: historyID, using: .main) { task in
            run(task, model: model) { await model.backgroundHistory() }
        }
        #endif
    }

    /// Asks iOS for the next runs; it decides when they happen.
    static func schedule(historyPending: Bool) {
        #if os(iOS)
        let refresh = BGAppRefreshTaskRequest(identifier: refreshID)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        submit(refresh)
        if historyPending {
            let history = BGProcessingTaskRequest(identifier: historyID)
            history.requiresNetworkConnectivity = true
            history.requiresExternalPower = true
            submit(history)
        } else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: historyID)
        }
        #endif
    }

    #if os(iOS)
    private static func submit(_ request: BGTaskRequest) {
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            log.info("Background task \(request.identifier) not scheduled: \(error)")
        }
    }

    /// Runs `work`, cancels it when iOS ends the task, and completes the task exactly once.
    private static func run(_ task: BGTask, model: AppModel, _ work: @escaping @MainActor () async -> Bool) {
        let box = TaskBox(task)
        let job = Task { @MainActor in
            let success = await work()
            box.complete(success: success && !Task.isCancelled)
            schedule(historyPending: model.history != .complete)
        }
        task.expirationHandler = {
            job.cancel()
            box.complete(success: false)
        }
    }

    private final class TaskBox: @unchecked Sendable {
        private let task: BGTask
        private let lock = NSLock()
        private var done = false

        init(_ task: BGTask) { self.task = task }

        func complete(success: Bool) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            task.setTaskCompleted(success: success)
        }
    }
    #endif
}
