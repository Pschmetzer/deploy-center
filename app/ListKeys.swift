// Deploy Center — The main list by keyboard (IDEEN-17 11): ↑/↓ move the highlighted row (the list's
// own selection, not the ticks), space ticks it, return opens its details. Nothing here deploys.

import Foundation

@MainActor
enum ListKeys {
    /// The row the highlight is on, among the rows shown; nil when it is gone (filtered away).
    static func item(_ key: String?, in visible: [Item]) -> Item? {
        guard let key else { return nil }
        return visible.first { Store.key($0) == key }
    }

    /// Space ticks only what a click could tick: a deployable row with no deploy running.
    static func canTick(_ i: Item) -> Bool { i.deployable && !i.state.isActive }

    /// Return opens the details only where the row has them (a linked repo).
    static func canOpen(_ i: Item) -> Bool { i.repo != nil }
}
