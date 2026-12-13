// Deploy Center — Whether a row matches the search box (`is:failed host:render api`), in one place: the main list
// filters with it, and the saved searches count with it how many rows each would show (IDEEN-21 9).

import Foundation

@MainActor
enum SearchFilter {
    /// The rule of the main list; `note` is the person's own note of the row (searched too, outside demo mode).
    static func matches(_ i: Item, _ q: SearchQuery, note: String?) -> Bool {
        if q.failed && !i.failed { return false }
        if q.waiting && !i.hasNewCommits { return false }
        if q.running && !i.state.isActive { return false }
        if let p = q.platform, i.platform.cli != p { return false }
        // In demo mode the real repo name must not be searchable.
        if let r = q.repo, Demo.on || !(i.repo ?? "").lowercased().contains(r) { return false }
        if q.text.isEmpty { return true }
        // In demo mode only the stand-in counts: typing a real name must not find the project.
        if Demo.on { return q.terms.allSatisfy { Row.matches(Demo.mask(i.name), $0) } }
        let hay = folded(i, note: note)
        return q.terms.allSatisfy { hay.contains(Self.fold($0)) }
    }

    /// In demo mode `repo:` finds nothing on purpose (real repo names must not be searchable); say so, so an empty list is not a mystery.
    static func demoRepoHint(_ q: SearchQuery) -> String? {
        guard Demo.on, q.repo != nil else { return nil }
        return L("Demo mode: repo: finds nothing, so real repo names stay hidden. Turn demo mode off (⇧⌘D) to search by repo.",
                 "Demo-Modus: repo: findet nichts, damit echte Repo-Namen verborgen bleiben. Schalte den Demo-Modus aus (⇧⌘D), um nach Repos zu suchen.")
    }

    static func fold(_ s: String) -> String { s.folding(options: Row.matchOptions, locale: nil) }

    /// The searchable text of a row, folded (case and accents) once and kept: a keystroke in the search box then
    /// folds the typed word only, not seven fields of every row. Rebuilt when any of the texts changes.
    private static var foldedCache: [String: (raw: String, folded: String)] = [:]
    private static func folded(_ i: Item, note: String?) -> String {
        let raw = [i.name, i.detail, i.domain ?? "", note ?? "", i.ref ?? "", i.headMsg ?? "", i.lastMsg ?? ""].joined(separator: "\u{1F}")
        let key = Store.key(i)
        if let hit = foldedCache[key], hit.raw == raw { return hit.folded }
        let f = fold(raw)
        if foldedCache.count > 5000 { foldedCache.removeAll() }
        foldedCache[key] = (raw, f)
        return f
    }

    /// How many of `items` a saved search would show.
    static func count(_ items: [Item], query: String, note: (Item) -> String?) -> Int {
        let q = SearchQuery(query)
        return items.filter { matches($0, q, note: note($0)) }.count
    }

    /// "is:failed host:render (3)"
    static func title(_ query: String, count: Int) -> String { "\(query) (\(count))" }
}
