import SwiftUI
import AppKit

/// Sidebar rows that open Claude Duet. Nothing is embedded; each opens its own app, or the website if the app is missing.
enum DuetLinks {
    static func open(appPath: String, fallback: String) {
        if FileManager.default.fileExists(atPath: appPath) {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: NSWorkspace.OpenConfiguration())
        } else if let url = URL(string: fallback) { NSWorkspace.shared.open(url) }
    }
    static func duet() { open(appPath: "/Applications/Claude Duet.app", fallback: "https://claude.ai") }
}

struct DuetLinkRows: View {
    var body: some View {
        GlassEffectContainer(spacing: 6) {
            VStack(spacing: 6) {
                row("Claude Duet", icon: "person.2.wave.2", action: DuetLinks.duet)
            }
        }
    }
    private func row(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13)).frame(width: 18)
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.forward").font(.system(size: 9)).foregroundStyle(T.faint)
            }
            .foregroundStyle(T.dim).padding(.horizontal, 12).frame(height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 10, style: .continuous))
    }
}
