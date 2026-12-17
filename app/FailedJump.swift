// Deploy Center — ⌥↓ / ⌥↑ in the main list (IDEEN-18 10): the keyboard highlight jumps to the next or
// previous failed row, in the order the list shows them, and wraps around. It only moves the highlight.

import Foundation

@MainActor
enum FailedJump {
    /// The key (`Store.key`) of the failed row after (or before) `key` among `rows`, wrapping at the ends.
    /// Starts at the top (or bottom) when nothing is highlighted; nil when no shown row failed.
    static func target(from key: String?, in rows: [Item], forward: Bool) -> String? {
        ListKeys.jump(from: key, in: rows, forward: forward) { Row.keyFigure($0) == .failed }
    }
}
