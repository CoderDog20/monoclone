import AppKit
import UserNotifications

/// Settings > General > Alerts. Both options are off by default.
/// Notifications need a real .app bundle; `swift run` and tests have none, so they no-op there
/// (UNUserNotificationCenter traps without a bundle identifier).
enum Notifier {
    private static var available: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    static func permission() async -> UNAuthorizationStatus? {
        guard available else { return nil }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    static func requestPermission() async throws -> Bool {
        guard available else { return false }
        return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// A popup is waiting for an answer: bounce the Dock icon and, if enabled, notify when the app is in the background.
    static func needsAnswer(title: String) {
        guard available else { return }
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Pref.notifications), !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = "MonoClone has a question"
        content.body = title
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Called when an agent turn ends.
    static func turnFinished(title: String, failed: Bool) {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: Pref.sounds) {
            NSSound(named: failed ? "Basso" : "Glass")?.play()
        }
        guard defaults.bool(forKey: Pref.notifications), available, NSApp?.isActive == false else { return }
        let content = UNMutableNotificationContent()
        content.title = failed ? "Agent stopped" : "Agent finished"
        content.body = title // session title only; never the transcript
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
