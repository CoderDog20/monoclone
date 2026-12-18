import SwiftUI

/// How much of the interface a small window keeps.
/// 0 = full, 1 = small (controls become orbs, usage becomes rings), 2 = tiny (model name hidden too).
/// Below `sidebarBelow` wide the sidebar leaves by itself and opens over the chat from the top bar.
enum Compact {
    static let sidebarBelow: CGFloat = 640
    static func level(width: CGFloat, height: CGFloat) -> Int {
        if width < 460 || height < 340 { return 2 }
        if width < 760 || height < 500 { return 1 }
        return 0
    }
}

private struct CompactKey: EnvironmentKey { static let defaultValue = 0 }
extension EnvironmentValues {
    var compact: Int {
        get { self[CompactKey.self] }
        set { self[CompactKey.self] = newValue }
    }
}

/// A round button like the orbs on the phone.
struct Orb: View {
    let icon: String
    var active = false
    var help = ""
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(active ? T.text : T.dim)
                .frame(width: 28, height: 28).background(Circle().fill(T.raised)).contentShape(Circle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}
