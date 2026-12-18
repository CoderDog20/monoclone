import SwiftUI

/// Shared Liquid Glass look for the side panel, settings and sheets. Neutral colors only.
enum GlassKit {
    static var cardRadius: CGFloat { T.radius(22) }
    static var innerRadius: CGFloat { T.radius(14) }
    static var controlRadius: CGFloat { T.radius(12) }
}

/// Liquid Glass that follows the Appearance settings: mode (regular, clear, off), intensity (a shade
/// over the glass when below 100) and frost (a blur material under it).
struct AppearanceGlass<S: Shape>: ViewModifier {
    let shape: S
    var interactive = false
    var tint: Color? = nil
    func body(content: Content) -> some View {
        let cfg = AppearanceStore.shared.config
        let dark = AppearanceStore.shared.isDark
        switch cfg.glassMode {
        case .off:
            content.background(shape.fill(T.menu)).overlay(shape.stroke(T.line))
        case .regular, .clear:
            let base = cfg.glassMode == .clear ? SwiftUI.Glass.clear : SwiftUI.Glass.regular
            let tinted = tint.map { base.tint($0) } ?? base
            content
                .background { if cfg.glassFrost > 0 { shape.fill(.ultraThinMaterial).opacity(cfg.glassFrost / 100) } }
                .glassEffect(interactive ? tinted.interactive() : tinted, in: shape)
                .overlay {
                    if cfg.glassIntensity < 100 {
                        shape.fill((dark ? Color.black : Color.white).opacity((1 - cfg.glassIntensity / 100) * 0.55)).allowsHitTesting(false)
                    }
                }
        }
    }
}

extension View {
    func appearanceGlass<S: Shape>(in shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(AppearanceGlass(shape: shape, interactive: interactive, tint: tint))
    }
}

extension View {
    /// A glass card: real Liquid Glass in a large continuous rounded rectangle.
    func glassCard(_ radius: CGFloat = GlassKit.cardRadius) -> some View {
        appearanceGlass(in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
    /// A quiet recessed well for fields and rows inside a glass card (no border, no tint).
    func glassWell(_ radius: CGFloat = GlassKit.controlRadius) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color(white: AppearanceStore.shared.isDark ? 1 : 0, opacity: 0.06)))
    }
}

/// Glass pill buttons for panels and sheets.
struct GlassButtonStyle: ButtonStyle {
    var prominent = false
    var danger = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .medium)).lineLimit(1)
            .foregroundStyle(danger ? T.del : T.text)
            .padding(.horizontal, 13).frame(height: 30)
            .appearanceGlass(in: Capsule(), interactive: true, tint: prominent ? T.accent.opacity(0.55) : nil)
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

/// Two or three option switcher drawn as a glass capsule with a lighter selected pill.
struct GlassSegmented: View {
    let options: [(id: String, title: String, icon: String?)]
    @Binding var selection: String
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.id) { o in
                Button { selection = o.id } label: {
                    Group {
                        if let icon = o.icon { Label(o.title, systemImage: icon) } else { Text(o.title) }
                    }
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(selection == o.id ? T.text : T.dim)
                    .padding(.horizontal, 11).frame(height: 28)
                    .background(Capsule().fill(selection == o.id ? Color.white.opacity(0.14) : .clear))
                    .contentShape(Capsule())
                }.buttonStyle(.plain)
            }
        }.padding(3).appearanceGlass(in: Capsule())
    }
}

extension View {
    /// Content fades out at the top and bottom edges instead of being sliced off by a hard line.
    func edgeFade(top: CGFloat = 18, bottom: CGFloat = 18) -> some View {
        mask(VStack(spacing: 0) {
            if top > 0 { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: top) }
            Color.black
            if bottom > 0 { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottom) }
        })
    }
}
