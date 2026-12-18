import SwiftUI

/// Same palette as the desktop app (Sources/MonoClone/Theme.swift).
enum T {
    static let bg = Color.black
    static let sidebar = Color(white: 0.075)
    static let panel = Color(white: 0.10)
    static let raised = Color(white: 0.155)
    static let panel2 = raised
    static let menu = Color(white: 0.12)
    static let hover = Color(white: 1, opacity: 0.055)
    static let selected = Color(white: 1, opacity: 0.085)
    static let line = Color(white: 1, opacity: 0.075)
    static let text = Color(white: 0.92)
    static let dim = Color(white: 0.56)
    static let faint = Color(white: 0.5)
    static let accent = Color(red: 0.91, green: 0.45, blue: 0.27)
    static let toggle = Color(white: 0.52)
    static let del = Color(red: 0.93, green: 0.35, blue: 0.35)
    static let add = Color(red: 0.35, green: 0.8, blue: 0.5)
    static let local = Color(red: 0.32, green: 0.78, blue: 0.62)
    static let cloud = Color(red: 0.96, green: 0.36, blue: 0.64)
    /// Sky blue, used for the 'could run offline on the iPhone' speed.
    static let offline = Color(red: 0.25, green: 0.68, blue: 1.0)
    static let codex = Color(red: 0.45, green: 0.42, blue: 1.0)
    /// Father's Claude login pink, as the usage ring.
    static let claudeFather = Color(red: 0.96, green: 0.36, blue: 0.64)
    /// Orange Claude, indigo Codex, green local, pink cloud.
    static func source(_ p: Prov) -> Color {
        switch p { case .claude: accent; case .codex: codex; case .ollama: local; case .openrouter: cloud }
    }
}

/// Message text size (Appearance in the three-dots menu): s, m or l.
enum TextSize {
    static let key = "chat.textSize"
    static func scale(_ v: String) -> CGFloat { v == "s" ? 0.88 : v == "l" ? 1.18 : 1 }
}

struct SourceBar: View {
    let provider: Prov
    var height: CGFloat = 14
    var body: some View { RoundedRectangle(cornerRadius: 1.5).fill(T.source(provider)).frame(width: 3, height: height) }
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
    let provider: Prov
    var size: CGFloat = 12
    var body: some View {
        if provider == .claude {
            ClaudeMark().fill(T.source(provider)).frame(width: size * 1.2, height: size * 1.2)
        } else {
            if provider == .codex {
                Image("OpenAIMark").resizable().renderingMode(.template).scaledToFit().foregroundStyle(T.source(provider)).frame(width: size * 1.1, height: size * 1.1)
            } else {
                Image(systemName: provider == .ollama ? "desktopcomputer" : "cloud")
                    .font(.system(size: size, weight: .bold)).foregroundStyle(T.source(provider))
            }
        }
    }
}

struct ProviderBadge: View {
    let provider: Prov
    var size: CGFloat = 22
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22)
                .fill(LinearGradient(colors: provider == .claude ? [Color(red: 0.9, green: 0.59, blue: 0.46), T.accent] : provider == .ollama ? [T.local.opacity(0.85), T.local.opacity(0.45)] : provider == .openrouter ? [T.cloud, T.cloud.opacity(0.55)] : [Color(red: 0.52, green: 0.58, blue: 1), Color(red: 0.32, green: 0.3, blue: 0.9)], startPoint: .top, endPoint: .bottom))
            if provider == .claude {
                ClaudeMark().fill(Color(white: 0.92)).frame(width: size * 0.64, height: size * 0.64)
            } else {
                if provider == .codex {
                    Image("OpenAIMark").resizable().renderingMode(.template).scaledToFit().foregroundStyle(.white).frame(width: size * 0.56, height: size * 0.56)
                } else {
                    Image(systemName: provider == .ollama ? "desktopcomputer" : "cloud.fill")
                        .font(.system(size: size * 0.53, weight: .medium)).foregroundStyle(.white)
                }
            }
        }.frame(width: size, height: size).overlay(RoundedRectangle(cornerRadius: size * 0.22).stroke(.white.opacity(0.18), lineWidth: 0.5))
    }
}

/// Raised rounded chip like the desktop composer's model, permission and effort buttons.
struct Chip<Content: View>: View {
    let action: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) { content }.font(.system(size: 12, weight: .medium)).foregroundStyle(T.text)
                .padding(.horizontal, 8).frame(height: 27).background(RoundedRectangle(cornerRadius: 6).fill(T.raised))
        }.buttonStyle(.plain)
    }
}
struct Chevron: View { var body: some View { Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(T.dim) } }

struct IconButton: View {
    let name: String
    var size: CGFloat = 16
    var label: String? = nil
    let action: () -> Void
    var body: some View { Button(action: action) { Image(systemName: name).font(.system(size: size)).foregroundStyle(T.dim).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(label ?? name) }
}

func price(_ v: Double?) -> String {
    guard let v else { return "" }
    if v <= 0 { return "free" }
    return v >= 10 ? String(format: "$%.0f", v) : v >= 0.1 ? String(format: "$%.2f", v) : String(format: "$%.3f", v)
}
func ageString(_ ms: Int) -> String {
    let s = Int(Date().timeIntervalSince1970) - ms / 1000
    return s < 60 ? "now" : s < 3600 ? "\(s / 60)m" : s < 86400 ? "\(s / 3600)h" : "\(s / 86400)d"
}
func leftString(_ resetMs: Int) -> String {
    let s = resetMs / 1000 - Int(Date().timeIntervalSince1970)
    if s <= 0 { return "reset" }
    let m = s / 60, h = m / 60, d = h / 24
    return d > 0 ? "\(d)d \(h % 24)h" : h > 0 ? "\(h)h \(m % 60)m" : m > 0 ? "\(m)m" : "<1m"
}

extension View {
    /// For back controls: the whole padded box taps, not just the arrow and the letters.
    /// Pair it with `.buttonStyle(.plain)`, which otherwise ignores the empty space around the label.
    func backTarget() -> some View { padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
}

/// Same wording the Mac uses for the sizes: neutral, borderless project tile.
struct ProjectTile: View {
    let title: String; let icon: String; let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(T.dim)
                Text(title).font(.system(size: 13)).foregroundStyle(T.text).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 84)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.045)))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }.buttonStyle(.plain)
    }
}

/// Liquid Glass on iOS 26, a plain neutral fill before that.
extension View {
    @ViewBuilder func glassShape<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false, fallback: Color = T.raised) -> some View {
        if #available(iOS 26.0, *) {
            if interactive { self.glassEffect(.regular.tint(tint).interactive(), in: shape) } else { self.glassEffect(.regular.tint(tint), in: shape) }
        } else {
            self.background(shape.fill(tint ?? fallback))
        }
    }
}
