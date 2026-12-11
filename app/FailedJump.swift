// Deploy Center — ⌥↓ / ⌥↑ in the main list (IDEEN-18 10): the keyboard highlight jumps to the next or
// previous failed row, in the order the list shows them, and wraps around. It only moves the highlight.

import Foundation

@MainActor
enum FailedJump {
    /// The key (`Store.key`) of the failed row after (or before) `key` among `rows`, wrapping at the ends.
    /// Starts at the top (or bottom) when nothing is highlighted; nil when no shown row failed.
    static func target(from key: String?, in rows: [Item], forward: Bool) -> String? {
        let keys = rows.map { Store.key($0) }
        let failed = rows.indices.filter { Row.keyFigure(rows[$0]) == .failed }
        guard let first = failed.first, let last = failed.last else { return nil }
        let at = key.flatMap { keys.firstIndex(of: $0) }
        if forward { return keys[failed.first { $0 > (at ?? -1) } ?? first] }
        return keys[failed.last { $0 < (at ?? keys.count) } ?? last]
    }
}
