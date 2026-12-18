import SwiftUI

/// Dark palette (2026-12-05 pass 5). The user found the earlier gray theme too light, so
/// the canvas is near-black and every surface steps up in small, even increments.
enum T {
    // Neutral grays, no blue bias. Surfaces are translucent so the window glass shows through.
    static var bg: Color { AppearanceStore.shared.palette.bg }
    /// Neutral black laid over the window's system material so the backdrop reads deep near-black, not grey.
    static var canvasShade: Color { AppearanceStore.shared.palette.canvasShade }
    static var sidebar: Color { AppearanceStore.shared.palette.sidebar }
    static var panel: Color { AppearanceStore.shared.palette.panel }
    static var raised: Color { AppearanceStore.shared.palette.raised }
    static var menu: Color { AppearanceStore.shared.palette.menu }
    static var hover: Color { AppearanceStore.shared.palette.hover }
    static var selected: Color { AppearanceStore.shared.palette.selected }
    static var line: Color { AppearanceStore.shared.palette.line }
    static var text: Color { AppearanceStore.shared.palette.text }
    static var dim: Color { AppearanceStore.shared.palette.dim }
    static var faint: Color { AppearanceStore.shared.palette.faint }
    static var accent: Color { AppearanceStore.shared.palette.accent }
    /// Switches use the neutral system accent instead of a blue.
    static var toggle: Color { AppearanceStore.shared.palette.toggle }
    static var add: Color { AppearanceStore.shared.palette.add }
    static var del: Color { AppearanceStore.shared.palette.del }
    /// Local (Ollama) models read green, cloud (OpenRouter) models read pink.
    static var local: Color { AppearanceStore.shared.palette.local }
    static var cloud: Color { AppearanceStore.shared.palette.cloud }
    /// Sky blue, used for the 'could run offline on the iPhone' speed.
    static var offline: Color { AppearanceStore.shared.palette.offline }
    static var codex: Color { AppearanceStore.shared.palette.codex }
    /// Source color: orange Claude, indigo-blue Codex, green local, sky-blue cloud.
    static func source(_ provider: Provider) -> Color {
        switch provider {
        case .claude: return accent; case .codex: return codex; case .ollama: return local; case .openrouter: return cloud
        case .antigravity: return AppearanceColor.color(CLIProviderSpec.antigravity.colorHex) ?? offline
        case .custom: return AppearanceColor.color(ProviderRegistry.specs.first { $0.id != CLIProviderSpec.antigravity.id }?.colorHex ?? "7C8CF8") ?? offline
        }
    }
    static func tint(_ provider: Provider) -> Color? {
        switch provider { case .ollama: return local; case .openrouter: return cloud; default: return nil }
    }
    /// Send button tint by destination: the chosen account's colour for subscriptions, local green, cloud violet.
    static func sendTint(_ provider: Provider, accountID: String?) -> Color {
        switch provider {
        case .claude, .codex, .antigravity, .custom: return ProviderRegistry.color(provider: provider, accountID: accountID)
        case .ollama: return local
        case .openrouter: return Color(red: 0.62, green: 0.55, blue: 0.95)
        }
    }
    static var sidebarW: CGFloat { CGFloat(AppearanceStore.shared.config.sidebarWidth) }
    /// Corner radius scaled by the user's corner setting.
    static func radius(_ base: CGFloat) -> CGFloat { AppearanceStore.shared.radius(base) }
    /// UI font that follows the family and size settings.
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular, design: Font.Design = .default) -> Font { AppearanceStore.shared.font(size, weight: weight, design: design) }
    /// Animation that follows the speed and reduce-motion settings.
    static func anim(_ seconds: Double = 0.2) -> Animation? { let d = AppearanceStore.shared.duration(seconds); return d == 0 ? nil : .easeInOut(duration: d) }
}

/// UserDefaults keys for settings that the Settings > General / Appearance pages expose.
/// Every key here is read somewhere in the app; nothing is a placeholder.
enum Pref {
    static let sounds = "pref.sounds"                 // Store: play a sound when a turn finishes
    static let notifications = "pref.notifications"   // Store: system notification when a turn finishes in the background
    static let wrapCode = "pref.wrapCode"             // Transcript: wrap code blocks
    static let notes = "pref.notes"                   // Sidebar ⋯ and Actions: show Notes entries
    static let terminalPlacement = "pref.terminalPlacement" // RootView: command panel Bottom / Side panel
    static let defaultPermission = "pref.defaultPermission" // Store: permission at launch
    static let defaultEffort = "pref.defaultEffort"   // Store: effort at launch
    static let ollamaContext = "pref.ollamaContext"   // ModelAgent: num_ctx for local chat
    static let ollamaRepeatPenalty = "pref.ollamaRepeatPenalty" // ModelAgent: repeat_penalty for local chat
    static let defaultRepeatPenalty = 1.1             // Mild; 1.0 is off. 1.35+ made small models drift into filler
    static let thinkBudget = "pref.thinkBudget"       // ReplyBudget: most thinking tokens before a local model is made to answer (0 = no limit)
    static let answerLimit = "pref.answerLimit"       // ReplyBudget: most answer tokens before a local reply is cut off (0 = no limit)
    static let systemSubscription = "pref.systemPrompt.subscription" // Claude Code and Codex
    static let systemLocal = "pref.systemPrompt.local"               // Ollama
    static let systemCloud = "pref.systemPrompt.cloud"               // OpenRouter
    static let ollamaKeepAlive = "pref.ollamaKeepAlive" // ModelAgent/Store: keep_alive for local chat and Load
}

/// Shared look for custom menus so they read as part of the app instead of stock AppKit
/// menus: icon + title + optional detail/shortcut rows. Shown with `.dropdown` (Dropdown.swift),
/// which adds the rounded surface, hairline border and shadow without a popover arrow.
struct MenuPanel<Content: View>: View {
    var width: CGFloat = 230
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 1) { content }
            .padding(5)
            .frame(width: width)
            .preferredColorScheme(AppearanceStore.shared.colorScheme)
    }
}

/// Real Liquid Glass for any view.
extension View {
    func liquidGlass(cornerRadius: CGFloat = 20, interactive: Bool = false) -> some View {
        appearanceGlass(in: RoundedRectangle(cornerRadius: T.radius(cornerRadius), style: .continuous), interactive: interactive)
    }
}

/// Capsule-shaped Liquid Glass (pills, chips, toolbars).
struct GlassCapsule: ViewModifier {
    var interactive = false
    func body(content: Content) -> some View {
        content.appearanceGlass(in: Capsule(), interactive: interactive)
    }
}
extension View {
    func glassCapsule(interactive: Bool = false) -> some View { modifier(GlassCapsule(interactive: interactive)) }
}

/// Glass surface for menus and popovers.
struct GlassPanel<Content: View>: View {
    var cornerRadius: CGFloat = 14
    @ViewBuilder var content: Content
    var body: some View {
        content.liquidGlass(cornerRadius: cornerRadius)
    }
}

struct MenuSection: View {
    let title: String
    var body: some View {
        Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(T.faint)
            .padding(.horizontal, 9).padding(.top, 6).padding(.bottom, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MenuDivider: View {
    var body: some View { Rectangle().fill(T.line).frame(height: 1).padding(.horizontal, 6).padding(.vertical, 4) }
}

struct MenuItem: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var shortcut: String? = nil
    var checked = false
    var chevron = false
    var tint: Color = T.dim
    var destructive = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(alignment: detail == nil ? .center : .top, spacing: 9) {
                Image(systemName: icon).font(.system(size: 12)).foregroundStyle(destructive ? T.del : tint)
                    .frame(width: 16).padding(.top, detail == nil ? 0 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(T.font(13)).foregroundStyle(destructive ? T.del : T.text).lineLimit(1)
                    if let detail {
                        Text(detail).font(.system(size: 11)).foregroundStyle(T.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 6)
                if let shortcut { Text(shortcut).font(.system(size: 11)).foregroundStyle(T.faint) }
                if checked { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(T.dim) }
                if chevron { Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(T.dim) }
            }
            .padding(.horizontal, 9).padding(.vertical, detail == nil ? 0 : 7)
            .frame(minHeight: 32 * AppearanceStore.shared.density) // reference menu rows are ~32pt
            .hoverRow(selected: checked && detail != nil)
        }.buttonStyle(.plain)
    }
}

struct HoverRow: ViewModifier {
    var selected = false
    @State private var h = false
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: T.radius(7)).fill(selected ? T.selected : (h ? T.hover : .clear)))
            .contentShape(Rectangle())
            .onHover { h = $0 }
    }
}
extension View {
    func hoverRow(selected: Bool = false) -> some View { modifier(HoverRow(selected: selected)) }
    /// For back and close controls: the whole padded box clicks, not just the arrow and the letters.
    /// Pair it with `.buttonStyle(.plain)`, which otherwise ignores the empty space around the label.
    func backTarget() -> some View { padding(.horizontal, 8).frame(minHeight: 32).contentShape(Rectangle()) }
}

struct IconButton: View {
    let name: String
    let actionName: String
    var size: CGFloat = 13
    /// Optional text beside the icon, so a toolbar button says what it does.
    var label: String? = nil
    var action: () -> Void = {}
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: name).font(.system(size: size)).foregroundStyle(T.dim)
                if let label { Text(label).font(.system(size: 12)).foregroundStyle(T.dim).lineLimit(1) }
            }
            .padding(.horizontal, label == nil ? 0 : 7)
            .frame(minWidth: 28, minHeight: 28).contentShape(Rectangle()).hoverRow()
        }.buttonStyle(.plain).accessibilityLabel(actionName)
    }
}

/// The Claude mark, as drawn in the Simple Icons set (24x24 grid; M, L, C and Z only).
struct ClaudeMark: Shape {
    private static let data = "M 4.714 15.956 L 9.432 13.308 L 9.511 13.078 L 9.432 12.95 L 9.201 12.95 L 8.412 12.902 L 5.716 12.829 L 3.379 12.732 L 1.114 12.61 L 0.543 12.489 L 0.009 11.785 L 0.064 11.432 L 0.543 11.111 L 1.229 11.171 L 2.747 11.275 L 5.024 11.432 L 6.675 11.53 L 9.122 11.785 L 9.511 11.785 L 9.565 11.627 L 9.432 11.53 L 9.329 11.432 L 6.973 9.836 L 4.423 8.148 L 3.087 7.176 L 2.365 6.684 L 2.001 6.223 L 1.843 5.215 L 2.498 4.493 L 3.379 4.553 L 3.603 4.614 L 4.496 5.3 L 6.402 6.776 L 8.892 8.609 L 9.256 8.913 L 9.402 8.809 L 9.42 8.737 L 9.256 8.463 L 7.902 6.017 L 6.457 3.527 L 5.813 2.495 L 5.643 1.876 C 5.583 1.621 5.54 1.409 5.54 1.147 L 6.287 0.134 L 6.7 0 L 7.695 0.134 L 8.114 0.498 L 8.734 1.913 L 9.735 4.141 L 11.29 7.17 L 11.745 8.069 L 11.988 8.901 L 12.079 9.156 L 12.237 9.156 L 12.237 9.01 L 12.364 7.304 L 12.601 5.209 L 12.832 2.514 L 12.911 1.755 L 13.287 0.844 L 14.034 0.352 L 14.617 0.631 L 15.096 1.317 L 15.03 1.761 L 14.744 3.612 L 14.186 6.515 L 13.821 8.457 L 14.034 8.457 L 14.277 8.215 L 15.26 6.909 L 16.912 4.845 L 17.64 4.025 L 18.49 3.121 L 19.037 2.69 L 20.069 2.69 L 20.828 3.819 L 20.488 4.985 L 19.425 6.332 L 18.545 7.474 L 17.282 9.174 L 16.493 10.534 L 16.566 10.643 L 16.754 10.625 L 19.607 10.018 L 21.149 9.738 L 22.989 9.423 L 23.821 9.811 L 23.912 10.206 L 23.584 11.013 L 21.617 11.499 L 19.31 11.961 L 15.874 12.774 L 15.831 12.805 L 15.88 12.865 L 17.428 13.011 L 18.09 13.047 L 19.711 13.047 L 22.728 13.272 L 23.517 13.794 L 23.991 14.432 L 23.912 14.917 L 22.698 15.537 L 21.058 15.148 L 17.233 14.237 L 15.922 13.909 L 15.74 13.909 L 15.74 14.019 L 16.833 15.087 L 18.836 16.897 L 21.344 19.228 L 21.471 19.805 L 21.15 20.26 L 20.81 20.212 L 18.606 18.554 L 17.756 17.807 L 15.831 16.186 L 15.704 16.186 L 15.704 16.356 L 16.147 17.006 L 18.49 20.527 L 18.612 21.608 L 18.442 21.96 L 17.835 22.173 L 17.167 22.051 L 15.795 20.127 L 14.38 17.959 L 13.239 16.016 L 13.099 16.095 L 12.425 23.35 L 12.109 23.721 L 11.381 24 L 10.774 23.539 L 10.452 22.792 L 10.774 21.316 L 11.162 19.392 L 11.478 17.862 L 11.763 15.961 L 11.933 15.33 L 11.921 15.288 L 11.781 15.306 L 10.349 17.273 L 8.169 20.218 L 6.445 22.063 L 6.032 22.227 L 5.316 21.857 L 5.382 21.195 L 5.783 20.606 L 8.169 17.57 L 9.608 15.688 L 10.537 14.602 L 10.531 14.444 L 10.476 14.444 L 4.138 18.56 L 3.008 18.706 L 2.523 18.25 L 2.583 17.504 L 2.814 17.261 L 4.721 15.949 Z"
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        var out = Path(), words = Self.data.split(separator: " ")[...]
        func point() -> CGPoint {
            let x = Double(words.popFirst() ?? "0") ?? 0, y = Double(words.popFirst() ?? "0") ?? 0
            return CGPoint(x: rect.midX + (x - 12) * scale, y: rect.midY + (y - 12) * scale)
        }
        while let command = words.popFirst() {
            switch command {
            case "M": out.move(to: point())
            case "L": out.addLine(to: point())
            case "C": let a = point(), b = point(); out.addCurve(to: point(), control1: a, control2: b)
            default: out.closeSubpath()
            }
        }
        return out
    }
}

struct ProviderIcon: View {
    let provider: Provider
    var size: CGFloat = 12
    var body: some View {
        if provider == .claude || provider == .codex {
            BrandMark(brand: provider == .claude ? .claude : .openai).foregroundStyle(T.source(provider)).frame(width: size * 1.2, height: size * 1.2)
        } else {
            Image(systemName: provider == .ollama ? "desktopcomputer" : provider == .openrouter ? "cloud" : "circle.hexagongrid.fill")
                .font(.system(size: size, weight: .bold)).foregroundStyle(T.source(provider))
        }
    }
}

struct ProviderBadge: View {
    let provider: Provider
    var size: CGFloat = 22
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22)
                .fill(LinearGradient(colors: provider == .claude ? [Color(red: 0.9, green: 0.59, blue: 0.46), T.accent] : provider == .ollama ? [T.local.opacity(0.85), T.local.opacity(0.45)] : provider == .openrouter ? [T.cloud, T.cloud.opacity(0.55)] : [Color(red: 0.52, green: 0.58, blue: 1), Color(red: 0.32, green: 0.3, blue: 0.9)], startPoint: .top, endPoint: .bottom))
            if provider == .claude || provider == .codex {
                BrandMark(brand: provider == .claude ? .claude : .openai).foregroundStyle(Color(white: 0.92)).frame(width: size * 0.64, height: size * 0.64)
            } else {
                Image(systemName: provider == .ollama ? "desktopcomputer" : provider == .openrouter ? "cloud.fill" : "circle.hexagongrid.fill")
                    .font(.system(size: size * 0.53, weight: .medium)).foregroundStyle(Color(white: 0.92))
            }
        }.frame(width: size, height: size)
            .overlay(RoundedRectangle(cornerRadius: size * 0.22).stroke(.white.opacity(0.10), lineWidth: 0.5))
    }
}

/// Kept for call sites; no longer draws anything now that the dot field is gone.
struct TextScrim: ViewModifier {
    func body(content: Content) -> some View {
        content
    }
}
extension View { func textScrim() -> some View { modifier(TextScrim()) } }

/// Buttons in the side panel, drawn like the chips under the chat box instead of the system's.
struct PanelButton: ButtonStyle {
    var prominent = false
    var danger = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            .foregroundStyle(prominent ? Color.black.opacity(0.85) : danger ? T.del : T.text)
            .padding(.horizontal, 10).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(prominent ? T.accent : T.raised))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(prominent ? Color.clear : T.line))
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

extension View {
    /// A text field in the app's own colors.
    func panelField() -> some View {
        textFieldStyle(.plain).foregroundStyle(T.text).padding(.horizontal, 9).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(T.panel))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(T.line))
    }
}

/// Thin colored bar marking where a model runs.
struct SourceBar: View {
    let provider: Provider
    var body: some View { Capsule().fill(T.source(provider)).frame(width: 3) }
}

/// One-time upgrade. Legacy cloud storage remains a compatibility alias for old clients.
enum PromptPolicy {
    static let versionKey = "pref.promptPolicyVersion"
    static let tags = "Use certainty tags sparingly. Normal answers, progress updates and changelogs need no tag. Use one [likely], [speculation] or [unverified] tag only when meaningful uncertainty affects the answer; use [confirmed] only when verification itself matters. Never tag every claim or bullet. Group any remaining uncertainty in one brief block. Fiction needs no certainty tags."
    static let quietStart = "Read local instructions silently. Do not open replies by announcing that you will read instructions or run a simple command. Start with useful task information, or perform the action without a preamble when no update is needed."
    static let finalChangelog = "After finishing all requested work and checks, give one complete final changelog covering every change, validation result, and anything still pending. Keep progress updates brief; they do not replace the final changelog. Do not announce completion while commands or required work are still running."

    static func revise(_ text: String, changelog: Bool = false) -> String {
        let cleaned = text.replacingOccurrences(of: #"Tag each claim once:.*?once\."#, with: "", options: .regularExpression)
            .components(separatedBy: "\n").filter {
                let line = $0.trimmingCharacters(in: .whitespaces)
                return !line.hasPrefix("Prefix claims with") && !line.hasPrefix("Tag claims once with")
            }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var result = cleaned
        if !result.contains(quietStart) { result += "\n\n" + quietStart }
        if !result.contains(tags) { result += "\n\n" + tags }
        if changelog && !result.contains(finalChangelog) { result += "\n\n" + finalChangelog }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func migrate(_ defaults: UserDefaults = .standard) {
        guard defaults.integer(forKey: versionKey) < 2 else { return }
        let keys = [Pref.systemSubscription, Pref.systemLocal, Pref.systemCloud]
        let previous = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.string(forKey: $0) ?? "") })
        defaults.set(previous, forKey: "pref.promptsBeforeDelivery20261209")
        var parts: [String] = []
        for key in [Pref.systemSubscription, Pref.systemCloud] {
            let text = (previous[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty && !parts.contains(text) { parts.append(text) }
        }
        let shared = revise(parts.joined(separator: "\n\n"), changelog: true)
        defaults.set(shared, forKey: Pref.systemSubscription)
        defaults.set(shared, forKey: Pref.systemCloud)
        defaults.set(revise(previous[Pref.systemLocal] ?? ""), forKey: Pref.systemLocal)
        defaults.set(2, forKey: versionKey)
    }
}


extension View {
    /// Leave room for the parent title bar and the sheet margin on short screens.
    func sheetSize(width: CGFloat, height: CGFloat) -> some View {
        let screen = NSApp?.keyWindow?.screen ?? NSScreen.main
        let bounds = screen?.visibleFrame.size ?? CGSize(width: width + 48, height: height + 96)
        return frame(width: min(width, max(240, bounds.width - 48)),
                     height: min(height, max(180, bounds.height - 96)))
    }
}
