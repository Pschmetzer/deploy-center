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
    /// The filter in use: it gets the tick in the menu.
    var current: ListShortcut?
    /// Whether the selected project is pinned: the menu says "Unpin" then.
    var pinned = false
    /// ⌘← and ⌘→: the repository group of the selected project (only while grouped by repository, IDEEN-74 ui 48).
    var collapse: (() -> Void)?
    var expand: (() -> Void)?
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
        case .waiting: L("Only waiting", "Nur wartende")
        case .building: L("Only building", "Nur laufende")
        case .failed: L("Only failed", "Nur fehlgeschlagene")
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
            // The filters in a menu of their own, each with a tick when it is in use.
            Menu(L("Filter", "Filter")) {
                ForEach(ListShortcut.allCases, id: \.self) { s in
                    Toggle(s.title, isOn: Binding(get: { list?.current == s }, set: { _ in list?.filter(s) }))
                        .keyboardShortcut(KeyEquivalent(Character("\(s.rawValue)")))
                        .disabled(list == nil || (s.rawValue > 4 && list?.twoHosts != true))
                }
            }
            Button(L("Search", "Suchen")) { list?.search() }.keyboardShortcut("f").disabled(list == nil)
            Button(L("Only changed projects", "Nur geänderte Projekte")) { list?.toggleChanged() }
                .keyboardShortcut("c", modifiers: [.command, .shift]).disabled(list == nil)
            Button(L("Group by repository", "Nach Repository gruppieren")) { list?.toggleGroups() }
                .keyboardShortcut("g", modifiers: [.command, .shift]).disabled(list == nil)
            Button(L("Collapse the selected project's group", "Gruppe des gewählten Projekts zuklappen")) { list?.collapse?() }
                .keyboardShortcut(.leftArrow, modifiers: .command).disabled(list?.collapse == nil)
            Button(L("Expand the selected project's group", "Gruppe des gewählten Projekts aufklappen")) { list?.expand?() }
                .keyboardShortcut(.rightArrow, modifiers: .command).disabled(list?.expand == nil)
            Divider()
            Button(L("Back to the list", "Zurück zur Liste")) { selected?.wrappedValue = nil }
                .keyboardShortcut("[").disabled(selected?.wrappedValue == nil)
        }
        // What acts on the selected project, apart from the filters and the navigation.
        CommandMenu(L("Project", "Projekt")) {
            Button(L("Copy the domain", "Domain kopieren")) { list?.copy?() }
                .keyboardShortcut("c").disabled(list?.copy == nil)
            // ⌘P prints everywhere on iPadOS: pinning is ⇧⌘P.
            Button(list?.pinned == true ? L("Unpin", "Lösen") : L("Pin", "Anheften")) { list?.pin?() }
                .keyboardShortcut("p", modifiers: [.command, .shift]).disabled(list?.pin == nil)
            Button(L("Hide until tomorrow morning", "Bis morgen früh ausblenden")) { list?.hide?() }
                .keyboardShortcut("h", modifiers: [.command, .shift]).disabled(list?.hide == nil)
            Divider()
            // Names gone in a second before a screen is shared; showing them again asks for Face ID (IDEEN-74 ui 1227).
            Button(L("Hide or show project names", "Projektnamen verbergen oder zeigen")) { NameMaskSwitch.toggle(store: PhoneStore.shared) }
                .keyboardShortcut("h", modifiers: [.command, .option])
        }
    }
}

struct ShortcutsView: View {
    private struct Row: Identifiable {
        let keys: String
        let text: String
        var id: String { keys }
    }
    private var sections: [(title: String, rows: [Row])] {
        [(L("Navigation", "Navigation"), [
            Row(keys: "⌘F", text: L("Search", "Suchen")), Row(keys: "⎋", text: L("Clear the search", "Suche leeren")),
            Row(keys: "⌘[", text: L("Back to the list", "Zurück zur Liste")), Row(keys: "⌘,", text: L("Settings", "Einstellungen"))]),
         (L("Filter", "Filter"), ListShortcut.allCases.map { Row(keys: "⌘\($0.rawValue)", text: $0.title) } + [
            Row(keys: "⇧⌘C", text: L("Only changed projects", "Nur geänderte Projekte")),
            Row(keys: "⇧⌘G", text: L("Group by repository", "Nach Repository gruppieren")),
            Row(keys: "⌘←", text: L("Collapse the selected project's group", "Gruppe des gewählten Projekts zuklappen")),
            Row(keys: "⌘→", text: L("Expand the selected project's group", "Gruppe des gewählten Projekts aufklappen"))]),
         (L("Actions", "Aktionen"), [
            Row(keys: "⌘R", text: L("Reload", "Neu laden")),
            Row(keys: "⌘C", text: L("Copy the selected project's domain", "Domain des gewählten Projekts kopieren")),
            Row(keys: "⇧⌘P", text: L("Pin or unpin", "Anheften oder lösen")),
            Row(keys: "⇧⌘H", text: L("Hide the selected project until tomorrow morning", "Ausgewähltes Projekt bis morgen früh ausblenden")),
            Row(keys: "⌥⌘H", text: L("Hide or show project names", "Projektnamen verbergen oder zeigen")),
            Row(keys: "⌘D", text: L("Deploy the selected project (asks first, then Face ID, Touch ID or code)", "Ausgewähltes Projekt deployen (fragt vorher, dann Face ID, Touch ID oder Code)")),
            Row(keys: "⌘O", text: L("Open the selected project's domain", "Domain des gewählten Projekts öffnen")),
            Row(keys: "⇧⌘R", text: L("Roll back the selected project (asks first, then Face ID, Touch ID or code)", "Ausgewähltes Projekt zurückrollen (fragt vorher, dann Face ID, Touch ID oder Code)")),
            Row(keys: "⌥⌘C", text: L("Copy the live SHA of the selected project", "Live-SHA des gewählten Projekts kopieren")),
            Row(keys: "⌘L", text: L("Build log of the selected project","Build-Log des gewählten Projekts")),
            Row(keys: "⌘Y", text: L("Recent deploys", "Letzte Deploys")),
            Row(keys: "⎋ / ⌘Z", text: L("Cancel a deploy that is about to start", "Einen gleich startenden Deploy abbrechen"))])]
    }
    var body: some View {
        List {
            ForEach(sections, id: \.title) { section in
                Section(section.title) {
                    ForEach(section.rows) { row in
                        LabeledContent(row.text) { KeyCaps(keys: row.keys) }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(row.text)
                            .accessibilityValue(Self.spoken(row.keys))
                    }
                }
            }
            Section {} footer: { Text(L("Hold ⌘ to see all shortcuts.", "Halte ⌘, um alle Kürzel zu sehen.")) }
        }
        .navigationTitle(L("Keyboard shortcuts", "Tastaturkürzel"))
    }

    /// "⇧⌘P" as VoiceOver should say it: "Shift Command P".
    static func spoken(_ keys: String) -> String {
        keys.map { c -> String in
            switch c {
            case "⌘": L("Command", "Befehl")
            case "⇧": L("Shift", "Umschalt")
            case "⌥": L("Option", "Wahl")
            case "⎋": L("Escape", "Escape")
            case "[": L("left bracket", "eckige Klammer auf")
            case ",": L("comma", "Komma")
            case "←": L("left arrow", "Pfeil nach links")
            case "→": L("right arrow", "Pfeil nach rechts")
            default: String(c)
            }
        }.joined(separator: " ")
    }
}

/// Keys drawn as key caps, not as monospaced text.
private struct KeyCaps: View {
    let keys: String
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, c in
                Text(String(c)).font(.callout.weight(.medium)).frame(minWidth: 22, minHeight: 22)
                    .padding(.horizontal, 4)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(.separator)))
            }
        }
        .accessibilityHidden(true)
    }
}
