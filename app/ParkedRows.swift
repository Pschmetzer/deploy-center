// Deploy Center — paused projects and those whose state is not known sit at the bottom of the usual order, folded
// away until opened: nothing there is waiting to go live.

import SwiftUI

@MainActor
enum ParkedRows {
    static func parks(_ i: Item) -> Bool { !i.selected && !i.state.isActive && (i.paused || Row.keyFigure(i) == .unknown) }

    /// The others in their order, then the parked ones when `show`, else without them. Pinned rows stay where they
    /// are; when nothing else is left, all rows show.
    static func arranged(_ rows: [Item], show: Bool, pinned: (Item) -> Bool) -> [Item] {
        let folds: (Item) -> Bool = { !pinned($0) && parks($0) }
        let parked = rows.filter(folds), rest = rows.filter { !folds($0) }
        return show || rest.isEmpty ? rest + parked : rest
    }
}

/// The last line of the list: how many are folded away, and a click that shows or hides them.
struct ParkedToggle: View {
    let count: Int
    @Binding var shown: Bool

    var body: some View {
        Button { shown.toggle() } label: {
            Label(L("Paused or unknown (\(count))", "Pausiert oder unbekannt (\(count))"), systemImage: shown ? "chevron.down" : "chevron.right")
                .font(.callout).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityValue(shown ? L("expanded", "aufgeklappt") : L("collapsed", "zugeklappt"))
    }
}
