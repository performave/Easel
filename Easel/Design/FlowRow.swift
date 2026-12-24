import SwiftUI

/// Lays children in rows, wrapping where they run out of room.
struct FlowRow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (i, p) in place(bounds.width, subviews).points.enumerated() { subviews[i].place(at: .init(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .init(width: min(bounds.width, subviews[i].sizeThatFits(.unspecified).width), height: nil)) }
    }
    private func place(_ width: CGFloat, _ views: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, most: CGFloat = 0, points: [CGPoint] = []
        for v in views {
            var s = v.sizeThatFits(.unspecified)
            if s.width > width { s = v.sizeThatFits(.init(width: width, height: nil)) }
            if x > 0, x + s.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(.init(x: x, y: y)); x += s.width + spacing; row = max(row, s.height); most = max(most, x - spacing)
        }
        return (.init(width: most, height: y + row), points)
    }
}
