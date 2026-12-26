// Deploy Center — The summary line above the list: the sentence on the left, the pills and costs on the right, on one
// line while both fit whole and on two when they do not. Nothing is cut off, and no view is built twice (a popover
// stays open while the window is resized).

import SwiftUI

/// Two views: `lead` and `trail`.
struct SummaryRows: Layout {
    var gap: CGFloat = 8
    /// The narrowest width it lays out for: asked for less (the window's smallest size), a sentence would wrap by letter.
    static let least: CGFloat = 320

    static func fitsOneLine(lead: CGFloat, trail: CGFloat, in width: CGFloat, gap: CGFloat) -> Bool {
        lead + gap + trail <= width
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let lead = subviews[0].sizeThatFits(.unspecified), trail = subviews[1].sizeThatFits(.unspecified)
        // Asked without a width, it says what one line takes: the quick filters go beside it only if that fits too.
        let all = lead.width + gap + trail.width
        let width = proposal.width.flatMap { $0.isFinite ? max($0, Self.least) : nil } ?? all
        if Self.fitsOneLine(lead: lead.width, trail: trail.width, in: width, gap: gap) {
            return CGSize(width: width, height: max(lead.height, trail.height))
        }
        let limit = ProposedViewSize(width: width, height: nil)
        return CGSize(width: width, height: subviews[0].sizeThatFits(limit).height + gap + subviews[1].sizeThatFits(limit).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let lead = subviews[0].sizeThatFits(.unspecified), trail = subviews[1].sizeThatFits(.unspecified)
        if Self.fitsOneLine(lead: lead.width, trail: trail.width, in: bounds.width, gap: gap) {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(lead))
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(trail))
            return
        }
        let limit = ProposedViewSize(width: bounds.width, height: nil)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading, proposal: limit)
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + subviews[0].sizeThatFits(limit).height + gap),
                          anchor: .topLeading, proposal: limit)
    }
}
