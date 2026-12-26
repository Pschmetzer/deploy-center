// Deploy Center — Named selection sets across platforms ("Shop: web + api + worker").
// A set is a name and the row keys (`Store.key`) of its projects. It only ticks rows; a deploy still
// goes through the usual question. Kept on this Mac only (UserDefaults), never sent anywhere.

import Foundation

enum SelectionSets {
    static let defaultsKey = "selectionSets"

    struct Set: Codable, Equatable {
        var name: String
        var keys: [String]
    }

    static func clean(_ name: String) -> String {
        name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func load(defaults: UserDefaults = .standard) -> [Set] {
        guard let data = defaults.data(forKey: defaultsKey), let sets = try? JSONDecoder().decode([Set].self, from: data) else { return [] }
        return sets
    }

    /// Saves under a name (same name, any case: replaced). Empty name or no keys: nothing saved.
    @discardableResult static func save(name: String, keys: [String], defaults: UserDefaults = .standard) -> Bool {
        let n = clean(name)
        let ks = Array(Swift.Set(keys)).sorted()
        guard !n.isEmpty, !ks.isEmpty else { return false }
        var sets = load(defaults: defaults).filter { $0.name.caseInsensitiveCompare(n) != .orderedSame }
        sets.append(Set(name: n, keys: ks))
        sets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard let data = try? JSONEncoder().encode(sets) else { return false }
        defaults.set(data, forKey: defaultsKey)
        return true
    }

    static func remove(name: String, defaults: UserDefaults = .standard) {
        let sets = load(defaults: defaults).filter { $0.name.caseInsensitiveCompare(clean(name)) != .orderedSame }
        if sets.isEmpty { defaults.removeObject(forKey: defaultsKey) }
        else if let data = try? JSONEncoder().encode(sets) { defaults.set(data, forKey: defaultsKey) }
    }

    /// The keys of a set that can be ticked now: deployable, not hidden, not running.
    static func tickable(_ set: Set, rows: [Item], hidden: (Item) -> Bool) -> [Item] {
        let wanted = Swift.Set(set.keys)
        return rows.filter { wanted.contains(Store.key($0)) && $0.deployable && !$0.state.isActive && !hidden($0) }
    }
}

extension Store {
    /// The keys of everything ticked now, across all tabs.
    var selectedKeys: [String] { Platform.allCases.flatMap { selected($0) }.map(Store.key) }

    /// Ticks the set's projects (what is ticked stays). Returns how many of its projects were ticked
    /// and how many could not be (gone, hidden, running or not deployable).
    @discardableResult func applySelectionSet(_ set: SelectionSets.Set) -> (ticked: Int, skipped: Int) {
        var ticked = 0
        for p in Platform.allCases {
            guard var rows = items[p] else { continue }
            let ids = Swift.Set(SelectionSets.tickable(set, rows: rows, hidden: isHidden).map(\.id))
            var touched = false
            for i in rows.indices where ids.contains(rows[i].id) { rows[i].selected = true; rows[i].tickedByFix = false; touched = true; ticked += 1 }
            if touched { items[p] = rows }
        }
        return (ticked, max(0, set.keys.count - ticked))
    }
}

/// The ticks as they were before something replaced them for one question ("Deploy repo …"): Cancel puts them back.
struct TickMemory: Equatable {
    /// Row key → whether "a fix ticked this" (`Item.tickedByFix`).
    let ticked: [String: Bool]
    let held: Swift.Set<String>
}

extension Store {
    func tickMemory() -> TickMemory {
        let rows = Platform.allCases.flatMap { selected($0) }
        return TickMemory(ticked: Dictionary(rows.map { (Store.key($0), $0.tickedByFix) }, uniquingKeysWith: { a, _ in a }), held: heldFixTicks)
    }

    func restoreTicks(_ memory: TickMemory) {
        for p in Platform.allCases {
            guard var rows = items[p] else { continue }
            var touched = false
            for i in rows.indices {
                let was = memory.ticked[Store.key(rows[i])]
                guard rows[i].selected != (was != nil) || rows[i].tickedByFix != (was ?? false) else { continue }
                rows[i].selected = was != nil; rows[i].tickedByFix = was ?? false; touched = true
            }
            if touched { items[p] = rows }
        }
        heldFixTicks = memory.held
    }
}
