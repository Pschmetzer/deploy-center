// Deploy Center — Only five paths are checked after going live: the person hears it when more were typed.

import Foundation

extension Store {
    /// `setHealthPath`, and a note when some of what was typed is left out.
    func saveHealthPaths(_ i: Item, _ text: String) {
        setHealthPath(i, text)
        let lost = Self.allPaths(text).count - Self.cleanPaths(text).count
        guard lost > 0 else { return }
        show(Toast(text: L("Only the first five paths are checked (\(lost) left out)",
                           "Nur die ersten fünf Pfade werden geprüft (\(lost) weggelassen)"), ok: false))
    }
}
