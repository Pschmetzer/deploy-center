// Deploy Center — lays the tools of the video editor (VideoEditor.swift) out in as many rows as the window needs.

import SwiftUI

/// Each view at its own size, one after another, a new row when the width is used up; centred in its row.
struct FlowRow: Layout {
    var gap: CGFloat = 8

    /// The rows for these widths: which views, and never an empty one.
    static func rows(_ widths: [CGFloat], in width: CGFloat, gap: CGFloat) -> [Range<Int>] {
        var out: [Range<Int>] = [], from = 0, x: CGFloat = 0
        for (i, w) in widths.enumerated() {
            if i > from, x + gap + w > width { out.append(from..<i); from = i; x = w } else { x += (i > from ? gap : 0) + w }
        }
        if from < widths.count { out.append(from..<widths.count) }
        return out
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let all = sizes.map(\.width).reduce(0, +) + gap * CGFloat(max(0, sizes.count - 1))
        let width = min(proposal.width ?? all, all)
        let rows = Self.rows(sizes.map(\.width), in: width, gap: gap)
        let height = rows.map { r in sizes[r].map(\.height).max() ?? 0 }.reduce(0, +) + gap * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width.map { $0.isFinite ? $0 : all } ?? all, height: height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        for r in Self.rows(sizes.map(\.width), in: bounds.width, gap: gap) {
            let high = sizes[r].map(\.height).max() ?? 0
            var x = bounds.minX
            for i in r {
                subviews[i].place(at: CGPoint(x: x, y: y + high / 2), anchor: .leading, proposal: ProposedViewSize(sizes[i]))
                x += sizes[i].width + gap
            }
            y += high + gap
        }
    }
}
