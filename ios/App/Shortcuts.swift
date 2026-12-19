// Deploy Center for iPad with a keyboard: the list's commands and the list of all shortcuts for Settings.

import SwiftUI

/// What the list offers the keyboard: its filters, and pinning the selected project.
struct ListActions {
    let filter: (ListShortcut) -> Void
    let pin: (() -> Void)?
    var search: () -> Void = {}
    var toggleChanged: () -> Void = {}
    var toggleGroups: () -> Void = {}
    /// Nil without a selected project (or one that is not waiting).
    var hide: (() -> Void)?
    var copy: (() -> Void)?
    /// ⌘5 and ⌘6 only with two hosts.
    var twoHosts = false
}
extension FocusedValues {
    @Entry var listActions: ListActions?
    /// The window's selected project: clearing it goes back to the list.
    @Entry var selectedKey: Binding<String?>?
}

extension ListShortcut {
    var title: String {
        switch self {
        case .all: L("All projects", "Alle Projekte")
        case .waiting: L("Waiting", "Wartend")
        case .building: L("Building", "Baut")
        case .failed: L("Failed", "Fehler")
        case .vercel: "Vercel"
        case .render: "Render"
        }
    }
}

struct ListCommands: Commands {
    @FocusedValue(\.listActions) private var list
    @FocusedValue(\.selectedKey) private var selected
    var body: some Commands {
        CommandGroup(after: .sidebar) {
            ForEach(ListShortcut.allCases, id: \.self) { s in
                Button(s.title) { list?.filter(s) }
                    .keyboardShortcut(KeyEquivalent(Character("\(s.rawValue)")))
                    .disabled(list == nil || (s.rawValue > 4 && list?.twoHosts != true))
            }
            Button(L("Search", "Suchen")) { list?.search() }.keyboardShortcut("f").disabled(list == nil)
            Button(L("Only changed projects", "Nur geänderte Projekte")) { list?.toggleChanged() }
                .keyboardShortcut("c", modifiers: [.command, .shift]).disabled(list == nil)
            Button(L("Group by repository", "Nach Repository gruppieren")) { list?.toggleGroups() }
                .keyboardShortcut("g", modifiers: [.command, .shift]).disabled(list == nil)
            Button(L("Hide the selected project until tomorrow morning", "Ausgewähltes Projekt bis morgen früh ausblenden")) { list?.hide?() }
                .keyboardShortcut("h", modifiers: [.command, .shift]).disabled(list?.hide == nil)
            Button(L("Copy the selected project's domain", "Domain des gewählten Projekts kopieren")) { list?.copy?() }
                .keyboardShortcut("c").disabled(list?.copy == nil)
            Button(L("Back to the list", "Zurück zur Liste")) { selected?.wrappedValue = nil }
                .keyboardShortcut("[").disabled(selected?.wrappedValue == nil)
            Button(L("Pin or unpin the selected project", "Ausgewähltes Projekt anheften oder lösen")) { list?.pin?() }
                .keyboardShortcut("p").disabled(list?.pin == nil)
        }
    }
}

struct ShortcutsView: View {
    private var rows: [(String, String)] {
        [("⌘R", L("Reload", "Neu laden")), ("⌘F", L("Search", "Suchen")), ("⎋", L("Clear the search", "Suche leeren")),
         ("⌘⇧C", L("Only changed projects", "Nur geänderte Projekte")), ("⌘⇧G", L("Group by repository", "Nach Repository gruppieren")),
         ("⌘⇧H", L("Hide the selected project until tomorrow morning", "Ausgewähltes Projekt bis morgen früh ausblenden")),
         ("⌘C", L("Copy the selected project's domain", "Domain des gewählten Projekts kopieren"))]
            + ListShortcut.allCases.map { ("⌘\($0.rawValue)", L("Filter: ", "Filter: ") + $0.title) }
            + [("⌘[", L("Back to the list", "Zurück zur Liste")),
               ("⌘P", L("Pin or unpin", "Anheften oder lösen")),
               ("⌘D", L("Deploy the selected project (asks first, then Face ID, Touch ID or code)", "Ausgewähltes Projekt deployen (fragt vorher, dann Face ID, Touch ID oder Code)")),
               ("⌘,", L("Settings", "Einstellungen"))]
    }
    var body: some View {
        List(rows, id: \.0) { row in
            LabeledContent(row.1) { Text(row.0).font(.body.monospaced()) }
        }
        .navigationTitle(L("Keyboard shortcuts", "Tastaturkürzel"))
    }
}
