// Deploy Center for iPhone — the list's helpers of IDEEN-74 ui part A (first half): first deploys, pin order, snooze
// wake-up, same changes as shown, the auto-deploy hint, long groups. No UI here: ios/Tests compiles this file.

import Foundation

extension DeployAllLabel {
    /// The shortcut for exactly one waiting project (ui 22).
    static func one(_ name: String) -> String { L("Deploy \(name) …", "\(name) deployen …") }
    /// The line of the "deploy all" question that names the first deploys apart (ui 20); nil when there are none.
    static func neverLine(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let list = PhoneProject.nameList(names)
        return names.count == 1 ? L("First deploy ever: \(list).", "Erster Deploy überhaupt: \(list).")
                                : L("First deploy ever for \(names.count): \(list).", "Erster Deploy überhaupt für \(names.count): \(list).")
    }
}

extension Snooze {
    /// When the next hidden project comes back: the list reads the set again then (ui 64).
    static func nextEnd(_ active: [String: Date], now: Date = Date()) -> Date? { active.values.filter { $0 > now }.min() }
}

extension Pins {
    /// A move inside the pins the list shows (`shown`, in pin order); pins the filter hides keep their places (ui 38).
    static func move(shown: [String], from offsets: IndexSet, to destination: Int, _ d: UserDefaults = .standard) {
        var moved = shown
        let picked = offsets.filter { $0 < moved.count }.map { moved[$0] }
        let before = offsets.filter { $0 < min(destination, moved.count) }.count
        moved = moved.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        moved.insert(contentsOf: picked, at: max(0, min(destination - before, moved.count)))
        let set = Set(shown)
        var next = moved.makeIterator()
        d.set(ordered(d).map { set.contains($0) ? (next.next() ?? $0) : $0 }, forKey: defaultsKey)
    }
    /// The pinned projects of `all` in the person's own order.
    static func inOrder(_ all: [PhoneProject], _ d: UserDefaults = .standard) -> [PhoneProject] {
        let order = ordered(d)
        let by = Dictionary(all.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return order.compactMap { by[$0] }
    }
}

extension SameChanges {
    /// "Same changes as …" for every section as shown, merged: the key of a repeat and the key of the row it repeats (ui 103, 104, 227).
    static func firstOf(sections: [[PhoneProject]]) -> [String: String] {
        sections.reduce(into: [String: String]()) { all, rows in all.merge(firstOf(rows)) { a, _ in a } }
    }
}

/// The auto-deploy hint can be put away until the number changes (ui 26).
enum AutoHint {
    static let defaultsKey = "autoHintDismissedCount"
    static func shows(count: Int, dismissed: Int) -> Bool { count > 0 && count != dismissed }
}

/// Long repository groups are cut like the "Up to date" section (ui 51): the number of rows to show, nil for all.
enum LongGroup {
    static let above = 15, to = 10
    static func cut(_ count: Int, open: Bool, searching: Bool) -> Int? { count > above && !open && !searching ? to : nil }
}
