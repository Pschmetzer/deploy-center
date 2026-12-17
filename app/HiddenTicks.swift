// Deploy Center — Ticked rows the list does not show (a search, a filter, a folded repo): the footer
// says how many, so a deploy never takes rows along that are out of sight (IDEEN-18 9).

import Foundation

@MainActor
enum HiddenTicks {
    /// The ticked rows that are not among the rows shown.
    static func count(selected: [Item], visible: [Item]) -> Int {
        let shown = Set(visible.map(Store.key))
        return selected.filter { !shown.contains(Store.key($0)) }.count
    }

    /// The rows on screen: those of a folded repo are not.
    static func unfolded(_ rows: [Item], collapsed: Set<String>) -> [Item] {
        RepoGroup.groups(rows).flatMap { g in g.showsHeader && g.repo.map { collapsed.contains($0) } == true ? [] : g.items }
    }

    static func text(_ n: Int) -> String {
        L("\(n) ticked \(n == 1 ? "row is" : "rows are") filtered out", "\(n) angehakte \(n == 1 ? "Zeile ist" : "Zeilen sind") ausgefiltert")
    }
}
