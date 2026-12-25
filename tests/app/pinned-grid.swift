// The pinned header and first column of a grid (PinnedGrid.swift): the offset the cells move by.
import Foundation

func suite_pinned_grid() {
    expect("pinned grid: the cells move with the scroll", GridScroll.offset(content: CGPoint(x: 30, y: 200), leading: 0, top: 0), CGPoint(x: 30, y: 200))
    expect("pinned grid: insets count", GridScroll.offset(content: CGPoint(x: -8, y: -20), leading: 8, top: 20), CGPoint.zero)
    expect("pinned grid: never before the start", GridScroll.offset(content: CGPoint(x: -40, y: -12), leading: 0, top: 0), CGPoint.zero)
    expect("pinned grid: a short name stays", GridScroll.short("acme/api"), "acme/api")
    expect("pinned grid: a long one is cut to the limit", GridScroll.short(String(repeating: "a", count: 200), 48).count, 48)
}
