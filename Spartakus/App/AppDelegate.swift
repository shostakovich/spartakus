import CloudKit
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Receives CloudKit's silent pushes: a receiver (Mac, iPad) fetches new day packages right away,
/// also while it runs in the background.
@MainActor
enum PushRouter {
    static weak var model: AppModel?

    static func handle(_ userInfo: [AnyHashable: Any]) async -> Bool {
        guard CKNotification(fromRemoteNotificationDictionary: userInfo) != nil, let model else { return false }
        await model.backgroundSync(reason: "push")
        return true
    }
}

#if os(iOS)
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if !DemoMode.isActive { application.registerForRemoteNotifications() }
        return true
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        await PushRouter.handle(userInfo) ? .newData : .noData
    }
}
#else
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if !DemoMode.isActive { NSApplication.shared.registerForRemoteNotifications() }
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        Task { _ = await PushRouter.handle(userInfo) }
    }
}
#endif
