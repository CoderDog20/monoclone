import SwiftUI

/// Lays out [controls, field, send]. Narrow: one row, field in the middle.
/// Tall: field full width on top, controls and send on a bottom row.
struct ComposerLayout: Layout {
    var text: String

    // Always measure against the inline proposal, even while the field is stacked.
    static func stacks(_ text: String, available: CGFloat) -> Bool {
        guard available >= 60 else { return true }
        if text.contains(where: { $0.isNewline }) { return true }
        let width = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14)]).width
        return ceil(width) + 12 + 4 > available
    }
    var gap: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let width = proposal.width ?? 480
        let c = subviews[0].sizeThatFits(.unspecified), s = subviews[2].sizeThatFits(.unspecified)
        if Self.stacks(text, available: width - c.width - s.width - 2 * gap) {
            let f = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
            return CGSize(width: width, height: f.height + gap + max(c.height, s.height))
        }
        let fw = max(60, width - c.width - s.width - 2 * gap)
        let f = subviews[1].sizeThatFits(ProposedViewSize(width: fw, height: nil))
        return CGSize(width: width, height: max(f.height, c.height, s.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let c = subviews[0].sizeThatFits(.unspecified), s = subviews[2].sizeThatFits(.unspecified)
        if Self.stacks(text, available: bounds.width - c.width - s.width - 2 * gap) {
            let f = subviews[1].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            subviews[1].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: f.height))
            let rowY = bounds.minY + f.height + gap, rowH = max(c.height, s.height)
            subviews[0].place(at: CGPoint(x: bounds.minX, y: rowY + rowH / 2), anchor: .leading, proposal: .unspecified)
            subviews[2].place(at: CGPoint(x: bounds.maxX, y: rowY + rowH / 2), anchor: .trailing, proposal: .unspecified)
            return
        }
        let fw = max(60, bounds.width - c.width - s.width - 2 * gap)
        let f = subviews[1].sizeThatFits(ProposedViewSize(width: fw, height: nil))
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: bounds.minX + c.width + gap, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: fw, height: f.height))
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
    }
}
