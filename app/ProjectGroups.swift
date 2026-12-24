// Deploy Center — Own groups for projects (IDEEN-NACHTRAG 35): a name per project, set from its menu, searched with
// `group:name`. Kept on this Mac only. A group only marks and filters; nothing is started or changed by it.

import SwiftUI
import AppKit

enum ProjectGroups {
    static let key = "projectGroups"

    /// What a typed name becomes: trimmed, spaces turned into "-" (a search word has no spaces), at most 30 characters; "" = none.
    nonisolated static func clean(_ raw: String) -> String {
        String(raw.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace).joined(separator: "-").prefix(30))
    }

    /// A typed name takes the spelling the group already has ("team-a" joins "Team-A"), so the list never shows one group twice.
    nonisolated static func canonical(_ name: String, among existing: some Sequence<String>) -> String {
        existing.first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
    }

    static func table(_ d: UserDefaults = .standard) -> [String: String] { (d.dictionary(forKey: key) as? [String: String]) ?? [:] }
    @MainActor static func of(_ i: Item, _ d: UserDefaults = .standard) -> String? { table(d)[Store.key(i)] }
    /// A group's colour, from its name (the same on every launch), so groups are told apart at a glance.
    nonisolated static func colorName(_ group: String) -> String {
        let names = ProjectColor.allCases.map(\.rawValue)
        return names[group.lowercased().unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 9973 } % names.count]
    }
    /// The group names in use, sorted.
    static func names(_ d: UserDefaults = .standard) -> [String] { Array(Set(table(d).values)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } }

    /// The same by `Store.key`, for a row dropped on a group chip.
    nonisolated static func setKey(_ key: String, _ name: String, _ d: UserDefaults = .standard) {
        var t = table(d); let n = canonical(clean(name), among: t.values.sorted())
        if n.isEmpty { t[key] = nil } else { t[key] = n }
        d.set(t, forKey: Self.key)
    }

    @MainActor static func set(_ i: Item, _ name: String, _ d: UserDefaults = .standard) {
        var t = table(d); let n = canonical(clean(name), among: t.values.sorted())
        if n.isEmpty { t[Store.key(i)] = nil } else { t[Store.key(i)] = n }
        d.set(t, forKey: key)
    }

    /// The question for a new group name; nil on Cancel.
    @MainActor static func ask() -> String? {
        let a = NSAlert()
        a.messageText = L("New group", "Neue Gruppe")
        a.informativeText = L("Find its projects later with group:name in the search.", "Die Projekte später mit group:name in der Suche finden.")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        a.accessoryView = f
        a.addButton(withTitle: L("Add", "Hinzufügen")); a.addButton(withTitle: L("Cancel", "Abbrechen"))
        NSApp.activate(ignoringOtherApps: true)
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let n = clean(f.stringValue)
        return n.isEmpty ? nil : n
    }
}

struct ProjectGroupMenu: View {
    let store: Store
    let item: Item
    var body: some View {
        let current = ProjectGroups.of(item)
        Menu(current.map { L("Group: \($0)", "Gruppe: \($0)") } ?? L("Group", "Gruppe")) {
            ForEach(ProjectGroups.names(), id: \.self) { n in
                Toggle(n, isOn: Binding(get: { current == n }, set: { _ in ProjectGroups.set(item, current == n ? "" : n); store.objectWillChange.send() }))
            }
            Button(L("New group …", "Neue Gruppe …")) { if let n = ProjectGroups.ask() { ProjectGroups.set(item, n); store.objectWillChange.send() } }
            if current != nil { Button(L("No group", "Keine Gruppe")) { ProjectGroups.set(item, ""); store.objectWillChange.send() } }
        }
    }
}
