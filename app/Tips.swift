// Deploy Center — A tip a day (FEA-111): one line in the menu bar about something the app can do.
// Off in Settings → General.

import AppKit

enum Tips {
    static let key = "tipOfTheDay"
    static var on: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// What a tip's click does: the thing the tip is about (never a deploy).
    enum Action: Equatable {
        case palette, shortcuts, journal, search(String), sample
    }
    struct Entry { let text: String; var action: Action? = nil }

    static var entries: [Entry] { [
        Entry(text: L("⌘K opens the command palette.", "⌘K öffnet die Befehlspalette."), action: .palette),
        Entry(text: L("Right-click a row: pin it, add a note, or set pages to check after a deploy.", "Rechtsklick auf eine Zeile: anheften, Notiz, oder Seiten für die Prüfung nach dem Deploy.")),
        Entry(text: L("Mark a project critical: going live then asks for its name.", "Ein Projekt als kritisch markieren: der Live-Gang fragt dann nach dem Namen.")),
        Entry(text: L("The simulator shows what auto-deploy would cost.", "Der Simulator zeigt, was Auto-Deploy kosten würde.")),
        Entry(text: L("⌘Y opens the deploy history; Figures shows when deploys fail.", "⌘Y öffnet den Deploy-Verlauf; Zahlen zeigt, wann Deploys fehlschlagen."), action: .journal),
        Entry(text: L("A preview deploy builds without touching production.", "Ein Vorschau-Deploy baut, ohne Live anzufassen.")),
        Entry(text: L("\(SettingsTab.deploy.path): wait a few seconds before a build starts, to cancel in time.", "\(SettingsTab.deploy.path): ein paar Sekunden warten, bevor ein Build startet, um rechtzeitig abzubrechen.")),
        Entry(text: L("Demo mode hides project names for screenshots.", "Der Demo-Modus verbirgt Projektnamen für Screenshots.")),
        // With VoiceOver on it is VoiceOver that speaks (Speech.say).
        Entry(text: NSWorkspace.shared.isVoiceOverEnabled ? L("⇧⌘U has VoiceOver say the summary.", "⇧⌘U lässt VoiceOver die Zusammenfassung sagen.")
                                                          : L("⇧⌘U reads the summary aloud.", "⇧⌘U liest die Zusammenfassung vor.")),
        Entry(text: L("A project can roll back by itself when its site fails the check (its details).", "Ein Projekt kann selbst zurückrollen, wenn seine Seite den Check nicht besteht (seine Details).")),
        Entry(text: L("Search understands words like is:failed, is:waiting and host:render – click to try is:failed.", "Die Suche versteht Wörter wie is:failed, is:waiting und host:render – klicke, um is:failed zu probieren."), action: .search("is:failed")),
        Entry(text: L("Shift-click a tick: everything between it and the last tick is ticked.", "⇧-Klick auf einen Haken: alles zwischen ihm und dem letzten Haken wird angehakt.")),
        Entry(text: L("⌥↓ jumps to the next failed row, ⇧⌥↓ to the next one that waits.", "⌥↓ springt zur nächsten fehlgeschlagenen Zeile, ⇧⌥↓ zur nächsten wartenden.")),
        Entry(text: L("⌘/ lists every keyboard shortcut.", "⌘/ listet alle Tastenkürzel."), action: .shortcuts),
        Entry(text: L("Save a search you use often: the bookmark next to the search field keeps it.", "Eine oft genutzte Suche speichern: das Lesezeichen neben dem Suchfeld behält sie.")),
        Entry(text: L("\(SettingsTab.costs.path): set a weekly deploy goal and see how the week goes.", "\(SettingsTab.costs.path): ein Wochenziel für Deploys setzen und sehen, wie die Woche läuft.")),
        Entry(text: L("Autofix hands a failed build to Claude, which opens a fix as a pull request.", "Autofix gibt einen fehlgeschlagenen Build an Claude, das den Fix als Pull Request öffnet.")),
        Entry(text: L("With several Claude accounts, ⌘K finds the one with the most room.", "Bei mehreren Claude-Konten findet ⌘K das mit den meisten Reserven."), action: .palette),
        Entry(text: L("\(SettingsTab.team.path): share projects and rules with your team.", "\(SettingsTab.team.path): Projekte und Regeln mit dem Team teilen.")),
        Entry(text: L("deploys perf status says whether this Mac has room for another test run.", "deploys perf status sagt, ob dieser Mac Platz für einen weiteren Testlauf hat.")),
    ] }

    /// A tip that fits what is going on comes before the day's one: a failed deploy, or a backlog with the speed mode off.
    static func entry(failed: Int, backlog: Int, speedOn: Bool, firstWeek: Entry? = nil, on day: Date = Date()) -> Entry {
        if failed > 0 { return Entry(text: L("A deploy failed: is:failed shows only those.", "Ein Deploy ist fehlgeschlagen: is:failed zeigt nur diese."), action: .search("is:failed")) }
        if backlog >= 10 && !speedOn {
            return Entry(text: L("\(backlog) pull requests wait: the speed mode (the bolt) merges them in parallel.",
                                 "\(backlog) Pull Requests warten: der Speed-Modus (Blitz) mergt sie parallel."))
        }
        return firstWeek ?? entry(on: day)
    }

    /// When the first start was finished; unset on a Mac that was set up before this was noted.
    static let firstDayKey = "firstDayAt"

    /// The first seven days: each day one of the steps this Mac has not taken yet; nil afterwards or when all are done.
    static func firstWeek(start: Date?, hasCheckPath: Bool, hasBudget: Bool, autoOn: Int, on day: Date = Date(), calendar: Calendar = .current) -> Entry? {
        guard let start, let n = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: day)).day,
              (0..<7).contains(n) else { return nil }
        var open: [String] = []
        if !hasCheckPath { open.append(L("Set a check path for one project: after each deploy its page is asked whether it answers.",
                                        "Setze für ein Projekt einen Prüfpfad: Nach jedem Deploy wird die Seite gefragt, ob sie antwortet.")) }
        if !hasBudget { open.append(L("Set a monthly budget in Settings: you hear before the builds cost more.",
                                      "Setze in den Einstellungen ein Monatsbudget: Du erfährst es, bevor die Builds mehr kosten.")) }
        if autoOn > 0 { open.append(L("\(autoOn) project(s) still build on every push: turn auto-deploy off where a push need not go live at once.",
                                      "\(autoOn) Projekt(e) bauen noch bei jedem Push: Schalte Auto-Deploy aus, wo ein Push nicht sofort live sein muss.")) }
        return open.isEmpty ? nil : Entry(text: open[n % open.count])
    }

    static var all: [String] { entries.map(\.text) }

    /// The same tip all day, the next one tomorrow.
    static func tip(on day: Date = Date(), calendar: Calendar = .current) -> String { entry(on: day, calendar: calendar).text }

    static func entry(on day: Date = Date(), calendar: Calendar = .current) -> Entry {
        let n = calendar.ordinality(of: .day, in: .era, for: day) ?? 0
        let list = entries
        return list[((n % list.count) + list.count) % list.count]
    }

    @MainActor static func run(_ a: Action) {
        switch a {
        case .palette: PaletteCenter.shared.requests += 1
        case .shortcuts: PaletteCenter.shared.ask("shortcuts")
        case .journal: PaletteCenter.shared.ask("journal")
        case .sample: PaletteCenter.shared.ask("sample")
        case .search(let q): PaletteCenter.shared.searchRequest = (PaletteCenter.shared.searchRequest.n + 1, q)
        }
    }
}
