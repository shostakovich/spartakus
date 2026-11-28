import Foundation
import SwiftData
import StrainCore

/// `--demo` on the command line: invented data in a store in memory. Nothing is read from or written to
/// Health, Oura, iCloud, the Keychain or the real settings.
enum DemoMode {
    static let data: DemoData? = ProcessInfo.processInfo.arguments.contains("--demo")
        ? DemoData(betaBlockerDays: showsJump ? 4 : 150) : nil
    static var isActive: Bool { data != nil }
    /// `--demo --empty`: the app as on its first start, with nothing to import.
    static let isEmpty = ProcessInfo.processInfo.arguments.contains("--empty")
    /// `--demo --calibrating`: the beta-blocker phase started two days ago, so its baseline is still forming.
    static let isCalibrating = ProcessInfo.processInfo.arguments.contains("--calibrating")
    /// `--demo --jump`: the beta blocker started four nights ago and is not entered yet, so Heute shows the resting
    /// heart rate jump and asks for the phase.
    static let showsJump = ProcessInfo.processInfo.arguments.contains("--jump")
    /// `--demo --igel leaves`: shows that moment of the Igel on Heute, whatever the demo day says.
    static let igelMoment: IgelMoment? = isActive ? argument(after: "--igel").flatMap(moment) : nil

    /// `--demo --problem offline`: a failed action of that kind, and the same as a background failure of iCloud.
    static let problem: Problem? = isActive ? argument(after: "--problem").flatMap(problem) : nil

    /// With `--problem`: the message belongs to the settings (on the Mac their own window).
    static let problemInSettings = ProcessInfo.processInfo.arguments.contains("--in-settings")

    private static func problem(_ name: String) -> Problem? {
        let kinds: [String: Problem.Kind] = [
            "offline": .offline, "icloud-account": .iCloudAccount, "icloud": .iCloud, "health-access": .healthAccess,
            "health": .health, "oura-setup": .ouraSetup, "oura-reconnect": .ouraReconnect, "oura-denied": .ouraDenied,
            "oura": .oura, "newer": .newerVersion, "unknown": .unknown,
        ]
        return kinds[name].map { Problem(kind: $0, detail: "<CKError 0x600000c0a1f0: \"Demo\" (0/0); \"Invented for --problem \(name)\">") }
    }

    private static func argument(after flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    private static func moment(_ name: String) -> IgelMoment? {
        switch name {
        case "warmup": .warmUp
        case "welcome": .welcome
        case "waiting": .noNightYet
        case "measure": .calibrating
        case "bedtime": .bedtime(isPast: false)
        case "late": .bedtime(isPast: true)
        case "enough": .enough
        case "leaves": .leaves
        case "proud": .goalReached
        case "rest": .restDay
        case "half": .halfPower
        case "night": .greatNight(hours: 8.5)
        case "ready": .ready
        default: nil
        }
    }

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
        if DemoMode.showsJump { settings.metrics.medication.phases = [] }
        if DemoMode.isCalibrating, !settings.metrics.medication.phases.isEmpty {
            settings.metrics.medication.phases[0].start = LocalDate(data.now, in: data.timeZone).adding(days: -2)
        }
        settings.deviceRole = .receiver
        return settings
    }
}
