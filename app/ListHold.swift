// Deploy Center — the list stays where it is read when a reload moves rows (sorted by waiting commits).
// The rule is plain data, so the tests can check it without a window.

import Foundation

enum ListHold {
    /// What the list shows: the rows in order, and how it was asked to sort and filter them.
    struct State: Equatable { let keys: [String]; let view: String }
    struct Target: Equatable { let key: String; let toTop: Bool }

    /// The row to scroll back to after `old` became `new`, or nil to leave the list alone: at the top,
    /// after a change the person made (another `view`), or when nothing on screen moved.
    static func target(old: State, new: State, onScreen: Set<String>, cursor: String?) -> Target? {
        guard old.view == new.view, let first = old.keys.first, !onScreen.isEmpty else { return nil }
        let now = Dictionary(new.keys.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        let seen = old.keys.enumerated().compactMap { at, key -> (key: String, shift: Int)? in
            guard onScreen.contains(key), let to = now[key] else { return nil }
            return (key, abs(to - at))
        }
        // The highlighted row first: that is what is being read.
        if let c = cursor, let row = seen.first(where: { $0.key == c }) { return row.shift == 0 ? nil : Target(key: c, toTop: false) }
        // At the very top the list stays at the top, so what now waits is seen.
        guard !onScreen.contains(first) else { return nil }
        // Else the row on screen that moved least; one that jumped across the list is not the place being read.
        guard let anchor = seen.min(by: { $0.shift < $1.shift }), seen.contains(where: { $0.shift != 0 }) else { return nil }
        return Target(key: anchor.key, toTop: anchor.key == seen.first?.key)
    }
}

/// The rows on screen. A class, so a row that scrolls in or out redraws nothing.
final class OnScreenRows { var keys: Set<String> = [] }
