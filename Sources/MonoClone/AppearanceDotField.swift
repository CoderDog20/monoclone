import SwiftUI

/// Optional dot-grid background driven by the Appearance settings. Off draws nothing.
/// Put it behind content with `.background(AppearanceDotField())` (it never takes clicks).
struct AppearanceDotField: View {
    var store = AppearanceStore.shared
    @State private var pointer: CGPoint?

    var body: some View {
        let cfg = store.config
        if cfg.dotStyle != .off {
            Canvas { ctx, size in
                let spacing = AppearanceDotField.spacing(density: cfg.dotDensity)
                let color = AppearanceColor.color(cfg.dotColorHex) ?? .white
                let reach = 60 + cfg.dotTrailReach * 220
                var y = spacing / 2
                while y < size.height {
                    var x = spacing / 2
                    while x < size.width {
                        var boost = 0.0
                        if cfg.dotStyle == .interactive, let p = pointer {
                            let d = hypot(Double(x - p.x), Double(y - p.y))
                            boost = max(0, 1 - d / reach)
                        }
                        let r = 1.0 + boost * (1 + cfg.dotBurst * 2)
                        let alpha = 0.12 + boost * 0.7
                        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color.opacity(alpha)))
                        x += spacing
                    }
                    y += spacing
                }
            }
            .allowsHitTesting(false)
            .overlay {
                if cfg.dotStyle == .interactive && !store.reduceMotion {
                    Color.clear.onContinuousHover { phase in
                        switch phase { case .active(let p): pointer = p; case .ended: pointer = nil }
                    }
                }
            }
        }
    }

    /// Grid step in points: 0 is sparse (40), 1 is dense (10).
    static func spacing(density: Double) -> CGFloat { CGFloat(40 - min(max(density, 0), 1) * 30) }
}
