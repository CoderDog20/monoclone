import SwiftUI
import AppKit

/// Whether the app is in front and visible. Animated tickers stop while it is not, so a hidden window costs nothing.
@MainActor
final class AppActivity: ObservableObject {
    static let shared = AppActivity()
    @Published private(set) var awake = true
    private init() {
        let center = NotificationCenter.default
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification, NSApplication.didChangeOcclusionStateNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        }
        refresh()
    }
    private func refresh() {
        let now = NSApp.map { $0.isActive && $0.occlusionState.contains(.visible) } ?? true
        if now != awake { awake = now }
    }
}

enum Ticking {
    /// Frame rates of the animated tickers.
    static let mascotInterval = 1.0 / 15
    static let statusInterval = 0.25
    /// A chat marked working with nothing running for it is a leftover (a crash, or an old overnight run).
    static let staleAfter: TimeInterval = 15 * 60
    static let staleServerAfter: TimeInterval = 6 * 3600

    /// Whether a "working" chat should animate. A task on this Mac always counts; otherwise only a recent mark does.
    static func isLive(working: Bool, hasTask: Bool, served: Bool, lastActivity: Date, now: Date = Date()) -> Bool {
        guard working else { return false }
        if hasTask { return true }
        return now.timeIntervalSince(lastActivity) < (served ? staleServerAfter : staleAfter)
    }
}

extension Store {
    func isLive(_ session: Session) -> Bool {
        Ticking.isLive(working: session.working, hasTask: hasLiveTask(session.id), served: RunTarget.of(session) == .server, lastActivity: session.touched)
    }
}
