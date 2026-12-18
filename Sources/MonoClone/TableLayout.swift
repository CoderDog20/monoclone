import SwiftUI

/// A table whose columns are sized by their text. Short columns keep their natural width;
/// long ones share what is left and wrap. Cells are given row by row.
struct TableLayout: Layout {
    let columns: Int

    /// `natural` is each column's width with nothing wrapped.
    static func widths(natural: [CGFloat], available: CGFloat) -> [CGFloat] {
        guard natural.reduce(0, +) > available else { return natural }
        var result = natural
        var open = Array(natural.indices)
        var left = available
        // Columns narrower than an equal share are settled first, which frees room for the rest.
        while !open.isEmpty {
            let share = left / CGFloat(open.count)
            let narrow = open.filter { natural[$0] <= share }
            if narrow.isEmpty {
                for column in open { result[column] = share }
                break
            }
            for column in narrow { left -= natural[column] }
            open.removeAll { narrow.contains($0) }
        }
        return result
    }

    private func measure(_ proposal: ProposedViewSize, _ cells: Subviews) -> (widths: [CGFloat], heights: [CGFloat]) {
        guard columns > 0 else { return ([], []) }
        var natural = [CGFloat](repeating: 0, count: columns)
        for (i, cell) in cells.enumerated() {
            natural[i % columns] = max(natural[i % columns], cell.sizeThatFits(.unspecified).width.rounded(.up))
        }
        let widths = Self.widths(natural: natural, available: proposal.width ?? .infinity)
        var heights = [CGFloat](repeating: 0, count: cells.count / columns)
        for (i, cell) in cells.enumerated() where i / columns < heights.count {
            let height = cell.sizeThatFits(.init(width: widths[i % columns], height: nil)).height
            heights[i / columns] = max(heights[i / columns], height)
        }
        return (widths, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = measure(proposal, subviews)
        return CGSize(width: size.widths.reduce(0, +), height: size.heights.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let size = measure(.init(width: bounds.width, height: nil), subviews)
        var y = bounds.minY
        for (row, height) in size.heights.enumerated() {
            var x = bounds.minX
            for (column, width) in size.widths.enumerated() {
                subviews[row * columns + column].place(at: CGPoint(x: x, y: y), proposal: .init(width: width, height: height))
                x += width
            }
            y += height
        }
    }
}
