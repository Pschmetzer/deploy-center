// Deploy Center — the pinned rows in the order the person dragged them into. Only the order: pinning itself is
// Store.togglePin. Kept as one line per project key.

import SwiftUI

enum PinOrder {
    static let key = "pinOrder"

    static func parse(_ raw: String) -> [String] { raw.split(separator: "\n").map(String.init) }

    /// The dragged order first; pins never dragged follow as they came.
    static func sorted<T>(_ pins: [T], order: [String], key: (T) -> String) -> [T] {
        let rank = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        return pins.enumerated().sorted {
            (rank[key($0.element)] ?? Int.max, $0.offset) < (rank[key($1.element)] ?? Int.max, $1.offset)
        }.map(\.element)
    }

    /// `dragged` takes the place of `target`; nil when nothing moves. `shown` is the order on screen, `old` the saved
    /// one: pins that are not on this tab keep their place behind.
    static func moved(_ dragged: String, onto target: String, shown: [String], old: [String]) -> [String]? {
        guard dragged != target, let from = shown.firstIndex(of: dragged), let to = shown.firstIndex(of: target) else { return nil }
        var new = shown
        new.remove(at: from)
        new.insert(dragged, at: to)
        return new + old.filter { !new.contains($0) }
    }
}

/// On a pinned row: another pinned row dropped here takes its place.
struct PinDrop: ViewModifier {
    let key: String
    let pinned: Bool
    /// The pinned rows as they are on screen, read when something is dropped.
    let shown: () -> [String]
    @AppStorage(PinOrder.key) private var raw = ""

    @ViewBuilder func body(content: Content) -> some View {
        if pinned {
            content.dropDestination(for: RowDrag.self) { rows, _ in
                guard let dragged = rows.first?.key,
                      let new = PinOrder.moved(dragged, onto: key, shown: shown(), old: PinOrder.parse(raw)) else { return false }
                raw = new.joined(separator: "\n")
                return true
            }
        } else {
            content
        }
    }
}
