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
        if Demo.on { return Row.matches(Demo.mask(i.name), q.text) }
        return Row.matches(i.name, q.text) || Row.matches(i.detail, q.text) || Row.matches(i.domain ?? "", q.text)
            || Row.matches(note ?? "", q.text) || Row.matches(i.ref ?? "", q.text)
            || Row.matches(i.headMsg ?? "", q.text) || Row.matches(i.lastMsg ?? "", q.text)
    }

    /// How many of `items` a saved search would show.
    static func count(_ items: [Item], query: String, note: (Item) -> String?) -> Int {
        let q = SearchQuery(query)
        return items.filter { matches($0, q, note: note($0)) }.count
    }

    /// "is:failed host:render (3)"
    static func title(_ query: String, count: Int) -> String { "\(query) (\(count))" }
}
