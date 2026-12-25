// Deploy Center — a Grid in a two-way ScrollView whose header row and first column stay in view. The cells move
// against the scroll position and cover what passes under them; the Grid keeps sizing columns to their content.

import SwiftUI

/// How far the grid is scrolled. Only the pinned cells watch it, so scrolling redraws nothing else.
final class GridScroll: ObservableObject {
    @Published var offset = CGPoint.zero

    /// The pinned column cannot be scrolled out of the way, so a long text in it is cut in the middle. Pure.
    static func short(_ s: String, _ most: Int = 48) -> String {
        s.count <= most ? s : String(s.prefix(most / 2)) + "…" + String(s.suffix(most - most / 2 - 1))
    }

    /// From the scroll view's figures; never negative (rubber band, content smaller than the view). Pure.
    static func offset(content: CGPoint, leading: CGFloat, top: CGFloat) -> CGPoint {
        CGPoint(x: max(0, content.x + leading), y: max(0, content.y + top))
    }
}

private struct PinnedCell: ViewModifier {
    @ObservedObject var scroll: GridScroll
    let top: Bool
    let leading: Bool

    func body(content: Content) -> some View {
        content
            // The whole cell, padding included, so nothing shows through between pinned cells.
            .padding(.horizontal, 6).padding(.vertical, 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(alignment: .bottom) { if top { Divider() } }
            .offset(x: leading ? scroll.offset.x : 0, y: top ? scroll.offset.y : 0)
            // The corner over the header, the header over the first column, both over the boxes: a click lands on what is seen.
            .zIndex(top ? (leading ? 3 : 2) : 1)
    }
}

extension View {
    /// A cell of the header row (`top`) or of the first column (`leading`). The Grid needs zero spacing.
    func pinned(_ scroll: GridScroll, top: Bool = false, leading: Bool = false) -> some View {
        modifier(PinnedCell(scroll: scroll, top: top, leading: leading))
    }

    /// On the ScrollView around the Grid.
    func pinsCells(_ scroll: GridScroll) -> some View {
        onScrollGeometryChange(for: CGPoint.self) {
            GridScroll.offset(content: $0.contentOffset, leading: $0.contentInsets.leading, top: $0.contentInsets.top)
        } action: { _, new in scroll.offset = new }
    }
}
