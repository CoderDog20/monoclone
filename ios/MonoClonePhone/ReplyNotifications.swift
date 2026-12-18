import SwiftUI
import UserNotifications

@MainActor
enum ReplyNotifications {
    static let key = "notifications.replies"

    static func post(for chat: Chat, failed: Bool) async {
        guard UserDefaults.standard.bool(forKey: key), UIApplication.shared.applicationState != .active,
              !chat.incognito, let reply = chat.messages.last, !reply.isUser, reply.done else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = "MonoClone"
        if reply.ask?.closed != true, reply.ask != nil { content.body = "A question needs your answer." }
        else if reply.continuation != nil { content.body = "A subscription reached its limit. You can keep going." }
        else { content.body = failed ? "A reply stopped early." : "Your reply is ready." }
        if settings.soundSetting == .enabled { content.sound = .default }
        let request = UNNotificationRequest(identifier: "reply." + chat.id + "." + reply.id, content: content, trigger: nil)
        try? await center.add(request)
    }
}

struct ReplyNotificationSettings: View {
    @AppStorage(ReplyNotifications.key) private var enabled = false
    @State private var status = UNAuthorizationStatus.notDetermined
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Reply notifications", isOn: Binding(get: { enabled }, set: { requested in
                if !requested { enabled = false; return }
                Task {
                    enabled = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
                    await refresh()
                }
            }))
            .disabled(status == .denied)
            Text("Get an alert when a reply finishes or needs your answer while MonoClone is still connected. iOS may suspend the connection after you leave the app.")
                .font(.system(size: 13)).foregroundStyle(T.dim)
            if status == .denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button { openURL(settings) } label: {
                    Text("Open iPhone Settings").font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).frame(minHeight: 44)
                        .glassShape(Capsule(), interactive: true, fallback: T.raised).foregroundStyle(T.text)
                }.buttonStyle(.plain)
            }
        }
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in Task { await refresh() } }
    }

    private func refresh() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if status == .denied { enabled = false }
    }
}
