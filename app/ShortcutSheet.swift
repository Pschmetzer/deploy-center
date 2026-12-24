// Deploy Center — The keyboard shortcuts per window, on ⌘/.

import SwiftUI

/// One shortcut: the keys as they are drawn ("⌘K") and what they do.
struct ShortcutEntry: Identifiable, Equatable {
    let keys: String
    let title: String
    var id: String { keys + title }
}

/// A window's shortcuts under its name.
struct ShortcutGroup: Identifiable, Equatable {
    let name: String
    let entries: [ShortcutEntry]
    var id: String { name }
}

/// The list is kept here, in one place, so the sheet cannot drift from what the menus say:
/// `ShortcutCatalog.groups` is what the tests check for duplicates inside a window.
enum ShortcutCatalog {
    static var groups: [ShortcutGroup] {
        [
            ShortcutGroup(name: L("Main window", "Hauptfenster"), entries: [
                .init(keys: "⌘1 – ⌘9", title: L("Switch the tab", "Tab wechseln")),
                .init(keys: "⌘F", title: L("Search", "Suchen")),
                .init(keys: "⌘K", title: L("Command palette", "Befehlspalette")),
                .init(keys: "⌘R", title: L("Reload", "Neu laden")),
                .init(keys: "⌘A", title: L("Tick everything that waits", "Alles mit Änderungen anhaken")),
                .init(keys: "⌘↩", title: L("Deploy the ticked projects (asks first)", "Angehakte Projekte deployen (fragt vorher)")),
                .init(keys: "⌘Y", title: L("Deploy history", "Deploy-Verlauf")),
                .init(keys: "⌥⌘F", title: L("Show failed only", "Nur Fehlgeschlagene zeigen")),
                .init(keys: "⇧⌘A", title: L("Untick all projects", "Alle Haken entfernen")),
                .init(keys: "⇧⌘C", title: L("Copy the names of the ticked projects", "Namen der angehakten Projekte kopieren")),
                .init(keys: "⌥⌘1 – ⌥⌘3", title: L("Quick filters: failed, waiting, running", "Schnellfilter: Fehler, wartend, läuft")),
                .init(keys: "⌥⌘4", title: L("Next platform (under All)", "Nächste Plattform (unter Alle)")),
                .init(keys: "⌥⌘5", title: L("Quick filter: migrations", "Schnellfilter: Migrationen")),
                .init(keys: "⌥⌘6", title: L("Quick filter: risk (migration, red, big queue)", "Schnellfilter: Risiko (Migration, rot, große Warteschlange)")),
                .init(keys: "⇧⌘U", title: L("Read the summary aloud", "Zusammenfassung vorlesen")),
                .init(keys: "↓", title: L("From the search field into the list", "Aus dem Suchfeld in die Liste")),
                .init(keys: "↑ / ↓", title: L("Move between the rows of the list", "Zwischen den Zeilen der Liste wechseln")),
                .init(keys: L("Space", "Leertaste"), title: L("Tick or untick the highlighted row", "Hervorgehobene Zeile an- oder abhaken")),
                .init(keys: "↩", title: L("Details of the highlighted row", "Details der hervorgehobenen Zeile")),
                .init(keys: "⎋", title: L("Clear the search and filters (in the list)", "Suche und Filter leeren (in der Liste)")),
                .init(keys: "⌥↓ / ⌥↑", title: L("Jump to the next / previous failed row", "Zur nächsten / vorigen fehlgeschlagenen Zeile springen")),
                .init(keys: "⇧⌥↓ / ⇧⌥↑", title: L("Jump to the next / previous row that waits to go live", "Zur nächsten / vorigen Zeile springen, die auf den Livegang wartet")),
                .init(keys: "⌘L", title: L("Build log of the highlighted row", "Build-Log der hervorgehobenen Zeile")),
                .init(keys: "⇧⌥⌘P", title: L("Pin or unpin the highlighted row", "Hervorgehobene Zeile anheften oder lösen")),
                .init(keys: "⌥⌘N", title: L("Note of the highlighted row", "Notiz der hervorgehobenen Zeile")),
                .init(keys: "⌥⌘O", title: L("Open the site of the highlighted row", "Seite der hervorgehobenen Zeile öffnen")),
                .init(keys: "⌥⌘S", title: L("Copy the summary of the highlighted row", "Zusammenfassung der hervorgehobenen Zeile kopieren")),
                .init(keys: "⌥⌘G", title: L("Open the repo of the highlighted row", "Repo der hervorgehobenen Zeile öffnen")),
                .init(keys: "⇧⌥⌘K", title: L("Check the site of the highlighted row now", "Seite der hervorgehobenen Zeile jetzt prüfen")),
                .init(keys: "⌥⌘C", title: L("Copy the site address of the highlighted row", "Seiten-Adresse der hervorgehobenen Zeile kopieren")),
                .init(keys: "⌥⌘E", title: L("Open the highlighted row in its own window", "Hervorgehobene Zeile in eigenem Fenster öffnen")),
                .init(keys: "⌥⌘U", title: L("Show the waiting commits of the highlighted row", "Wartende Commits der hervorgehobenen Zeile zeigen")),
                .init(keys: "⌥⌘I", title: L("Copy the live commit of the highlighted row", "Live-Commit der hervorgehobenen Zeile kopieren")),
                .init(keys: "⌥⌘A", title: L("Copy the repo address of the highlighted row", "Repo-Adresse der hervorgehobenen Zeile kopieren")),
                .init(keys: "⌥⌘T", title: L("Pages to check after deploy for the highlighted row", "Seiten für die Prüfung nach dem Deploy der hervorgehobenen Zeile")),
                .init(keys: "⌥⌘B", title: L("Monthly budget of the highlighted row (Vercel)", "Monatsbudget der hervorgehobenen Zeile (Vercel)")),
                .init(keys: "⌥⌘X", title: L("Turn Critical on or off for the highlighted row", "Kritisch der hervorgehobenen Zeile ein- oder ausschalten")),
                .init(keys: "⇧⌥⌘D", title: L("Open the dashboard of the highlighted row", "Dashboard der hervorgehobenen Zeile öffnen")),
                .init(keys: "J / K", title: L("Highlight the next / previous row", "Nächste / vorherige Zeile hervorheben")),
                .init(keys: "/", title: L("Go to the search box", "Zum Suchfeld")),
                .init(keys: "G", title: L("Go live with the highlighted row (asks first)", "Hervorgehobene Zeile live stellen (fragt vorher)")),
                .init(keys: "⌥⌘↩", title: L("Deploy the highlighted row (asks first)", "Hervorgehobene Zeile deployen (fragt vorher)")),
                .init(keys: "⌥⌘.", title: L("Cancel the deploy of the highlighted row", "Deploy der hervorgehobenen Zeile abbrechen")),
                .init(keys: "⌥⌘R", title: L("Build the highlighted row again if it failed (asks first; a failed preview starts again at once)", "Hervorgehobene Zeile nochmal bauen, wenn sie fehlschlug (fragt vorher; eine fehlgeschlagene Vorschau startet gleich neu)")),
                .init(keys: "⌃⌘H", title: L("Hide the highlighted row", "Hervorgehobene Zeile ausblenden")),
                .init(keys: "⌥⌘V", title: L("Copy the waiting commits of the highlighted row", "Wartende Commits der hervorgehobenen Zeile kopieren")),
                .init(keys: "⌥⌘L", title: L("Copy the error of the highlighted row", "Fehler der hervorgehobenen Zeile kopieren")),
                .init(keys: "⌥⌘J", title: L("Copy the note of the highlighted row", "Notiz der hervorgehobenen Zeile kopieren")),
                .init(keys: "⌥⌘Y", title: L("Copy the name of the highlighted row", "Namen der hervorgehobenen Zeile kopieren")),
                .init(keys: "I", title: L("Quick look at the highlighted row", "Schnellblick auf die hervorgehobene Zeile")),
                .init(keys: "⌃⌘1 – ⌃⌘9", title: L("Saved searches", "Gespeicherte Suchen")),
                .init(keys: "⌘/", title: L("This list", "Diese Liste")),
            ]),
            ShortcutGroup(name: L("Browser", "Browser"), entries: [
                .init(keys: "⌘T", title: L("New tab", "Neuer Tab")),
            ]),
            ShortcutGroup(name: L("Going through findings", "Befunde durchgehen"), entries: [
                .init(keys: "B", title: L("Fix", "Beheben")),
                .init(keys: "K", title: L("No bug", "Kein Bug")),
                .init(keys: "S", title: L("In 14 days", "In 14 Tagen")),
                .init(keys: "→", title: L("Skip", "Weiter")),
            ]),
            ShortcutGroup(name: L("Build log and details", "Build-Log und Details"), entries: [
                .init(keys: "⌘F", title: L("Find in the log", "Im Log suchen")),
                .init(keys: "⌘+  /  ⌘−", title: L("Larger or smaller text", "Größere oder kleinere Schrift")),
                .init(keys: "esc", title: L("Close", "Schließen")),
            ]),
            ShortcutGroup(name: L("Details window", "Details-Fenster"), entries: [
                .init(keys: "⌘↩", title: L("Deploy the newest waiting commit (asks first)", "Neuesten wartenden Commit deployen (fragt vorher)")),
                .init(keys: "⌘L", title: L("Build log", "Build-Log")),
                .init(keys: "⌘O", title: L("Open site", "Seite öffnen")),
                .init(keys: "⌘R", title: L("Reload", "Neu laden")),
            ]),
            ShortcutGroup(name: L("Command palette", "Befehlspalette"), entries: [
                .init(keys: "Home  /  End", title: L("First or last entry", "Erster oder letzter Eintrag")),
                .init(keys: "⇞  /  ⇟", title: L("Eight entries up or down (page up, page down)", "Acht Einträge hoch oder runter (Bild auf, Bild ab)")),
                .init(keys: "⌃N  /  ⌃P", title: L("Next or previous entry", "Nächster oder voriger Eintrag")),
            ]),
            ShortcutGroup(name: L("Claude Code sessions", "Claude-Code-Sitzungen"), entries: [
                .init(keys: "⌘F", title: L("Search the sessions (with two or more)", "Sitzungen durchsuchen (ab zwei)")),
                .init(keys: "⌘R", title: L("Read the sessions now", "Sitzungen jetzt lesen")),
                .init(keys: "⌘J", title: L("Message to the session that has waited longest", "Nachricht an die Sitzung, die am längsten wartet")),
                .init(keys: "⌘]  /  ⌘[", title: L("Next or previous order", "Nächste oder vorige Sortierung")),
                .init(keys: "esc", title: L("Clear the search (in the search field)", "Suche leeren (im Suchfeld)")),
            ]),
            VideoProject.shortcuts,
            ShortcutGroup(name: L("Sheets and questions", "Blätter und Rückfragen"), entries: [
                .init(keys: "↩", title: L("The highlighted button", "Der hervorgehobene Knopf")),
                .init(keys: "esc", title: L("Cancel or close", "Abbrechen oder schließen")),
                .init(keys: "⌘D", title: L("Deploy, in a question about a risky deploy", "Deployen, bei einer Rückfrage zu einem riskanten Deploy")),
            ]),
            ShortcutGroup(name: L("Everywhere", "Überall"), entries: [
                .init(keys: "⌘O", title: L("Open Deploy Center (menu bar)", "Deploy Center öffnen (Menüleiste)")),
                .init(keys: "⌘1 – ⌘9", title: L("Show a waiting project (menu bar, menu open)", "Wartendes Projekt zeigen (Menüleiste, Menü offen)")),
                .init(keys: "⌘R", title: L("Reload (menu bar, menu open)", "Neu laden (Menüleiste, Menü offen)")),
                .init(keys: "⇧⌘D", title: L("Demo mode", "Demo-Modus")),
                .init(keys: "⌥⌘P", title: L("Performance of this Mac", "Leistung dieses Macs")),
                .init(keys: "⌃⌘B", title: L("Report", "Bericht")),
                .init(keys: "⇧⌘T", title: L("Daily tasks", "Tägliche Aufgaben")),
                .init(keys: "⌃⌘V", title: L("Video editor", "Video-Editor")),
                .init(keys: "⌘,", title: L("Settings", "Einstellungen")),
                .init(keys: "⌘Q", title: L("Quit", "Beenden")),
            ]),
        ]
    }

    /// The shown list as Markdown, a heading per window (IDEEN-33 10).
    static func markdown(_ groups: [ShortcutGroup]) -> String {
        groups.map { g in "## \(g.name)\n\n" + g.entries.map { "- `\($0.keys)` \($0.title)" }.joined(separator: "\n") }
            .joined(separator: "\n\n")
    }

    /// The groups whose entries match every word of `query` in their title or keys (IDEEN-27 10); groups left
    /// empty are dropped. An empty query keeps all.
    static func filtered(_ groups: [ShortcutGroup], _ query: String) -> [ShortcutGroup] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return groups }
        return groups.compactMap { g in
            let hit = g.entries.filter { e in words.allSatisfy { (e.title + " " + e.keys).lowercased().contains($0) } }
            return hit.isEmpty ? nil : ShortcutGroup(name: g.name, entries: hit)
        }
    }
}

/// ⌘/: a sheet that lists the shortcuts, grouped per window.
struct ShortcutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Keyboard shortcuts", "Tastenkürzel")).font(.title3.bold())
            TextField(L("Search, e.g. log or ⌥⌘", "Suchen, z. B. Log oder ⌥⌘"), text: $query).textFieldStyle(.roundedBorder)
            let shown = ShortcutCatalog.filtered(ShortcutCatalog.groups, query)
            if shown.isEmpty {
                Text(L("No shortcut matches.", "Kein Tastenkürzel passt.")).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(shown) { g in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(g.name).font(.headline).accessibilityAddTraits(.isHeader)
                            ForEach(g.entries) { e in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(e.title)
                                    Spacer(minLength: 12)
                                    Text(e.keys).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                                }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(e.title)
                                .accessibilityValue(e.keys)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button(L("Copy", "Kopieren")) { Pasteboard.copy(ShortcutCatalog.markdown(shown)) }
                    .disabled(shown.isEmpty)
                    .help(L("Copy the shown shortcuts as Markdown", "Die gezeigten Tastenkürzel als Markdown kopieren"))
                Spacer()
                Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 440, height: 480)
    }
}
