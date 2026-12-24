// Deploy Center — "Clear the selection": with more than three ticks gone at once, there is a way back.

import Foundation

extension Store {
    func clearTicks(_ scopes: [Platform]) {
        let had = scopes.flatMap { selected($0) }.map { (platform: $0.platform, id: $0.id) }
        for p in scopes { clearSelection(p) }
        guard had.count > 3 else { return }
        show(Toast(text: L("\(had.count) ticks cleared", "\(had.count) Haken entfernt"), ok: true, undoLabel: L("Undo", "Rückgängig"), undo: { [weak self] in
            for t in had where self?.items[t.platform]?.first(where: { $0.id == t.id })?.selected == false { self?.toggle(t.platform, t.id) }
        }))
    }
}
