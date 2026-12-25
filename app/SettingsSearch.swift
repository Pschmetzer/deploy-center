// Deploy Center — the search field under the Settings tabs: type a word, jump to the tab and the part.

import SwiftUI

enum SettingsSearch {
    struct Entry: Identifiable, Equatable {
        let en: String, de: String
        let tab: SettingsTab
        var anchor: String? = nil
        /// More words to find it by, both languages.
        var words = ""
        var id: String { tab.rawValue + "/" + en }
        var title: String { L(en, de) }
    }

    static let entries: [Entry] = [
        Entry(en: "General", de: "Allgemein", tab: .general, anchor: "general", words: "menu bar menüleiste dock login anmelden reload neu laden"),
        Entry(en: "Language", de: "Sprache", tab: .general, anchor: "general", words: "english deutsch german"),
        Entry(en: "Keep awake", de: "Wach halten", tab: .general, anchor: "general", words: "sleep lock screen amphetamine lid ruhezustand sperre bildschirm deckel zugeklappt"),
        Entry(en: "Notifications", de: "Mitteilungen", tab: .general, anchor: "notifications", words: "quiet hours ruhezeit reminder erinnerung sound ton summary benachrichtigung"),
        Entry(en: "Updates", de: "Updates", tab: .general, anchor: "updates", words: "version"),
        Entry(en: "Platforms and keys", de: "Plattformen und Schlüssel", tab: .platforms, words: "vercel render netlify token api key account konto health gesundheit"),
        Entry(en: "Projects", de: "Projekte", tab: .projects, words: "pinned angeheftet hidden ausgeblendet notes notizen check path prüfpfad"),
        Entry(en: "Deploy", de: "Deploy", tab: .deploy, anchor: "deploy", words: "parallel undo rückgängig confirm bestätigen"),
        Entry(en: "Automatic deploy", de: "Automatischer Deploy", tab: .deploy, anchor: "autoDeploy", words: "schedule zeitplan daily täglich"),
        Entry(en: "Deploy window", de: "Deploy-Fenster", tab: .deploy, anchor: "window", words: "freeze holiday feiertag sperre"),
        Entry(en: "Deploy rules", de: "Deploy-Regeln", tab: .deploy, anchor: "rules", words: "hold anhalten regel"),
        Entry(en: "Autoship", de: "Autoship", tab: .deploy, anchor: "autoship", words: "automatic automatisch commits"),
        Entry(en: "Auto-deploy guard", de: "Auto-Deploy-Wächter", tab: .deploy, anchor: "guard", words: "guard wächter git connected"),
        Entry(en: "Pull requests", de: "Pull Requests", tab: .deploy, anchor: "prs", words: "merge mergen"),
        Entry(en: "Speed mode", de: "Speed-Modus", tab: .deploy, anchor: "speed", words: "backlog rückstau parallel"),
        Entry(en: "Evening report", de: "Abendbericht", tab: .deploy, anchor: "evening", words: "report bericht"),
        Entry(en: "Background jobs", de: "Hintergrund-Jobs", tab: .deploy, anchor: "jobs", words: "launchd morning morgenbericht disk speicher backup sicherung"),
        Entry(en: "Costs and budget", de: "Kosten und Budget", tab: .costs, words: "money geld budget prices preise savings ersparnis"),
        Entry(en: "Claude accounts", de: "Claude-Konten", tab: .claude, anchor: "claudeAI", words: "claude.ai account"),
        Entry(en: "What Claude may do without asking", de: "Was Claude ohne Nachfrage darf", tab: .claude, anchor: "approvals", words: "permission approve bypass auto mode freigabe bestätigen fenster modus"),
        Entry(en: "Autofix", de: "Autofix", tab: .claude, anchor: "autofix", words: "failed build fehlgeschlagen fix"),
        Entry(en: "Nightly check", de: "Nächtliche Prüfung", tab: .claude, anchor: "nightly", words: "repo leak secrets"),
        Entry(en: "Codex bug scan", de: "Codex-Bugsuche", tab: .claude, anchor: "codex", words: "codex openai bugs scan prüfen"),
        Entry(en: "Scheduled tasks", de: "Geplante Aufgaben", tab: .tasks, words: "tasks aufgaben presets"),
        Entry(en: "iPhone link", de: "iPhone-Kopplung", tab: .iphone, words: "phone handy pair koppeln"),
        Entry(en: "Remote control from the iPhone", de: "Fernsteuerung vom iPhone", tab: .iphone, words: "remote fernsteuern steuern control screen bildschirm terminal phone handy"),
        Entry(en: "Rollback and undo", de: "Rollback und Rückgängig", tab: .deploy, anchor: "deploy", words: "rollback zurückrollen undo previous version vorherige"),
        Entry(en: "Preview deploys", de: "Vorschau-Deploys", tab: .deploy, anchor: "deploy", words: "preview vorschau branch"),
        Entry(en: "Deploy confirmation", de: "Deploy-Bestätigung", tab: .deploy, anchor: "deploy", words: "ask first single frage einzeln"),
        Entry(en: "Merge pull requests automatically", de: "Pull Requests automatisch mergen", tab: .deploy, anchor: "prs", words: "merge conflicts konflikte ignore checks"),
        Entry(en: "Speed mode live window", de: "Speed-Modus live", tab: .deploy, anchor: "speed", words: "capsule kapsel collect einsammeln"),
        Entry(en: "Monthly budget", de: "Monatsbudget", tab: .costs, words: "limit warning warnung vercel billing abrechnung"),
        Entry(en: "Build minutes", de: "Build-Minuten", tab: .costs, words: "kosten costs minutes preview"),
        Entry(en: "Failed build fix", de: "Fehlgeschlagene Builds beheben", tab: .claude, anchor: "autofix", words: "autofix error fehler repair reparieren pr"),
        Entry(en: "Claude sessions and usage", de: "Claude-Sitzungen und Verbrauch", tab: .claude, anchor: "claudeAI", words: "limit cloud local lokal tokens"),
        Entry(en: "Terminal on the iPhone", de: "Terminal auf dem iPhone", tab: .iphone, words: "remote fernsteuerung shell command befehl"),
        Entry(en: "Screen sharing to the iPhone", de: "Bildschirm auf dem iPhone", tab: .iphone, words: "remote fernsteuerung screenshot screen"),
        Entry(en: "iPhone app uploads (Apple data)", de: "iPhone-Apps hochladen (Apple-Daten)", tab: .iphone, anchor: "apple", words: "app store connect api key schlüssel issuer team id testflight p8"),
        Entry(en: "Command palette shortcut", de: "Tastenkürzel der Befehlspalette", tab: .general, anchor: "general", words: "hot key palette befehlspalette cmd k"),
        Entry(en: "Demo mode", de: "Demo-Modus", tab: .general, anchor: "general", words: "mask names namen maskieren screenshots"),
        Entry(en: "Practice project", de: "Übungsprojekt", tab: .general, anchor: "practice", words: "example beispiel try ausprobieren rollback autofix sandbox"),
        Entry(en: "Export and import settings", de: "Einstellungen exportieren und importieren", tab: .general, anchor: "general", words: "backup sicherung transfer move umziehen"),
        Entry(en: "Startup items", de: "Startdienste", tab: .general, anchor: "general", words: "login autostart launch agents"),
        Entry(en: "Observer mode", de: "Beobachter-Modus", tab: .team, words: "read only nur lesen viewer"),
        Entry(en: "Hidden projects", de: "Ausgeblendete Projekte", tab: .projects, words: "hide ausblenden show zeigen archive archiv"),
        Entry(en: "Account tags", de: "Konto-Markierungen", tab: .platforms, words: "label color farbe account konto"),
        Entry(en: "Team", de: "Team", tab: .team, words: "shared repo gemeinsam approval freigabe two-person vier-augen freeze sperrzeit roles rollen policy regeln deploy-center.json"),
        Entry(en: "Team chat", de: "Team-Chat", tab: .team, anchor: "teamChat", words: "slack teams discord webhook message meldung notify"),
        Entry(en: "Certificates", de: "Zertifikate", tab: .platforms, anchor: "certs", words: "certificate zertifikat ssl tls https expiry ablauf"),
        Entry(en: "Site checks", de: "Seiten-Checks", tab: .platforms, anchor: "siteChecks", words: "dns tls seo sitemap headers links security.txt website seite check"),
        Entry(en: "Previews to clean up", de: "Vorschauen zum Aufräumen", tab: .platforms, anchor: "previews", words: "preview vorschau stale alt cleanup"),
        Entry(en: "Pictures of the site", de: "Bilder der Seite", tab: .projects, anchor: "siteShot", words: "screenshot bildschirmfoto picture bild vorher nachher"),
        Entry(en: "iOS Simulator", de: "iOS-Simulator", tab: .general, anchor: "general", words: "simulator xcode ios sim"),
        Entry(en: "Help and shortcuts", de: "Hilfe und Kurzbefehle", tab: .help, words: "keyboard tastatur shortcut diagnostics diagnose"),
    ]

    /// Every word of the query must be in the title (either language), the tab or the extra words.
    static func matches(_ query: String, in all: [Entry] = entries) -> [Entry] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return [] }
        return all.filter { e in
            let hay = [e.en, e.de, e.tab.title, e.words].joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }
}

struct SettingsSearchBar: View {
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            ForEach(SettingsSearch.matches(query).prefix(6)) { e in
                Button { open(e) } label: {
                    HStack {
                        Label(e.title, systemImage: e.tab.symbol)
                        Spacer()
                        Text(e.tab.title).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.horizontal, 12)
            }
            if !query.trimmingCharacters(in: .whitespaces).isEmpty && SettingsSearch.matches(query).isEmpty {
                Text(L("Nothing found.", "Nichts gefunden.")).foregroundStyle(.secondary).padding(.horizontal, 12)
            }
            TextField(L("Search all settings", "Alle Einstellungen durchsuchen"), text: $query)
                .textFieldStyle(.roundedBorder).padding(.horizontal, 12).padding(.bottom, 8)
                .onSubmit { if let e = SettingsSearch.matches(query).first { open(e) } }
        }
        .background(.bar)
    }

    private func open(_ e: SettingsSearch.Entry) {
        SettingsNav.prepare(e.tab, anchor: e.anchor)
        query = ""
    }
}
