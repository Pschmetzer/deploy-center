// Deploy Center — Only five paths are checked after going live: the person hears it when more were typed.

import Foundation

extension Store {
    /// `setHealthPath`, and a note when some of what was typed is left out.
    func saveHealthPaths(_ i: Item, _ text: String) {
        setHealthPath(i, text)
        let kept = Self.cleanPaths(text)
        let lost = Self.allPaths(text).count - kept.count
        // "/he alth" is saved as "/he%20alth": say so, or the check asks for a page nobody meant.
        if lost == 0, !text.contains("%20"), let odd = kept.first(where: { $0.contains("%20") }) {
            show(Toast(text: L("Saved with the space as %20: \(odd)", "Mit dem Leerzeichen als %20 gesichert: \(odd)"), ok: false))
        }
        guard lost > 0 else { return }
        show(Toast(text: L("Only the first five paths are checked (\(lost) left out)",
                           "Nur die ersten fünf Pfade werden geprüft (\(lost) weggelassen)"), ok: false))
    }
}
