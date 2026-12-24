// Deploy Center — the main search finds more than projects: settings, actions of the command palette, windows.

import SwiftUI

enum FeatureSearch {
    enum Group: Int, CaseIterable {
        case settings, action, view
        var title: String {
            switch self {
            case .settings: return L("Settings", "Einstellungen")
            case .action: return L("Actions", "Aktionen")
            case .view: return L("Views", "Ansichten")
            }
        }
    }
    enum Target: Equatable {
        case settings(SettingsTab, String?)
        case window(String)
        /// A request to the main window ("journal"), see `PaletteCenter.ask`.
        case ask(String)
        /// The command palette, with this text typed in.
        case palette(String)
    }
    struct Hit: Identifiable, Equatable {
        let group: Group
        let title: String
        let symbol: String
        let target: Target
        var id: String { "\(group.rawValue)/\(title)" }
    }

    struct Place {
        let en: String, de: String, symbol: String, words: String, target: Target
    }
    /// The windows and views; what else a menu opens is in the palette's list and not repeated here.
    static let places: [Place] = [
        Place(en: "Project table", de: "Projekt-Tabelle", symbol: "tablecells", words: "table tabelle spalten columns sortieren sort commits kosten cost", target: .window("projecttable")),
        Place(en: "Deploy history", de: "Deploy-Verlauf", symbol: "clock.arrow.circlepath", words: "journal history verlauf journal rollback zurückrollen", target: .ask("journal")),
        Place(en: "Cloud sessions", de: "Cloud-Sitzungen", symbol: "cloud", words: "claude sessions sitzungen cloud", target: .window("sessions")),
        Place(en: "Claude Code sessions", de: "Claude-Code-Sitzungen", symbol: "terminal", words: "control sessions sitzungen terminal steuern", target: .window("control")),
        Place(en: "Review Inbox", de: "Review-Eingang", symbol: "tray.full", words: "pull requests pr review comments kommentare konflikte", target: .window("prinbox")),
        Place(en: "Agents", de: "Agents", symbol: "person.2", words: "agents ki claude", target: .window("agents")),
        Place(en: "Info Center", de: "Info-Center", symbol: "info.circle", words: "insights findings funde changes änderungen", target: .window("info")),
        Place(en: "Speed mode live", de: "Speed-Modus live", symbol: "bolt", words: "speed merge backlog", target: .window("speed")),
        Place(en: "Report", de: "Bericht", symbol: "doc.text", words: "report week woche insights", target: .window("report")),
        Place(en: "Free disk space", de: "Speicher freigeben", symbol: "internaldrive", words: "disk clean aufräumen platte", target: .window("clean")),
        Place(en: "Daily tasks", de: "Tägliche Aufgaben", symbol: "checklist", words: "presets tasks aufgaben", target: .window("presets")),
        Place(en: "Repo upkeep", de: "Repo-Pflege", symbol: "arrow.triangle.branch", words: "repos branches pflege", target: .window("repos")),
        Place(en: "Startup items", de: "Startdienste", symbol: "power", words: "login autostart anmeldeobjekte", target: .window("startup")),
        Place(en: "App updates", de: "App-Updates", symbol: "arrow.down.app", words: "updates versions", target: .window("updates")),
        Place(en: "Sample projects", de: "Beispielprojekte", symbol: "shippingbox", words: "demo sample beispiel", target: .window("sample")),
        Place(en: "Video editor", de: "Video-Editor", symbol: "film", words: "video movie cut schnitt schneiden reel openmontage", target: .window("video")),
        Place(en: "Performance", de: "Leistung", symbol: "gauge.with.dots.needle.67percent", words: "performance load memory swap mac last speicher verlauf charts", target: .window("performance")),
        Place(en: "Wall display", de: "Wandanzeige", symbol: "tv", words: "wall display monitor anzeige", target: .window("wall")),
    ]

    /// Each word of the query must be in the text, ignoring case and accents.
    static func fits(_ query: String, _ texts: [String]) -> Bool {
        let words = paletteFold(query).split(separator: " ")
        guard !words.isEmpty else { return false }
        let hay = paletteFold(texts.joined(separator: " "))
        return words.allSatisfy { hay.contains($0) }
    }

    /// At most `limit` hits, settings first, then actions, then views. Filters (`is:`, `platform:`) are for the list: no hits.
    /// `commands` are the palette's lines (only its actions count); the palette's own list is the one source for them.
    static func hits(_ query: String, commands: [PaletteCommand] = [], limit: Int = 6) -> [Hit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, !q.contains(":") else { return [] }
        let settings = SettingsSearch.matches(q).map {
            Hit(group: .settings, title: $0.title, symbol: $0.tab.symbol, target: .settings($0.tab, $0.anchor))
        }
        let actions: [Hit] = commands.compactMap { c in
            guard case .action = c.kind, fits(q, c.texts) else { return nil }
            return Hit(group: .action, title: c.title, symbol: c.symbol, target: .palette(c.texts.first ?? c.title))
        }
        let views = places.filter { fits(q, [$0.en, $0.de, $0.words]) }.map {
            Hit(group: .view, title: L($0.en, $0.de), symbol: $0.symbol, target: $0.target)
        }
        // Settings are the likeliest wish and the longest list: at most 3 of them, so actions and views get room.
        let capped = Array(settings.prefix(3)) + Array(actions.prefix(2)) + Array(views.prefix(2))
        let rest = settings.dropFirst(3) + actions.dropFirst(2) + views.dropFirst(2)
        return Array((capped + rest).prefix(limit)).sorted { $0.group.rawValue < $1.group.rawValue }
    }

    @MainActor static func open(_ h: Hit, openSettings: () -> Void, openWindow: (String) -> Void) {
        switch h.target {
        case .settings(let tab, let anchor): SettingsNav.prepare(tab, anchor: anchor); NSApp.activate(ignoringOtherApps: true); openSettings()
        case .window(let id): openWindow(id); NSApp.activate(ignoringOtherApps: true)
        case .ask(let kind): PaletteCenter.shared.ask(kind)
        case .palette(let text): PaletteCenter.shared.prefill = text; PaletteCenter.shared.open(in: NSApp.keyWindow)
        }
    }
}

/// Under the search field: what else fits the words, one line per group, a click opens it.
struct FeatureHits: View {
    let store: Store
    let query: String
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    /// The first hit, for Return in the search field.
    static func first(_ query: String, store: Store) -> FeatureSearch.Hit? {
        FeatureSearch.hits(query, commands: PaletteCommands.all(store)).first
    }

    var body: some View {
        let hits = FeatureSearch.hits(query, commands: PaletteCommands.all(store))
        if !hits.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(FeatureSearch.Group.allCases, id: \.rawValue) { g in
                        let mine = hits.filter { $0.group == g }
                        if !mine.isEmpty {
                            Text(g.title + ":").font(.caption).foregroundStyle(.secondary)
                            ForEach(mine) { h in
                                Button { FeatureSearch.open(h, openSettings: { openSettings() }, openWindow: { openWindow(id: $0) }) } label: {
                                    Label(h.title, systemImage: h.symbol)
                                }
                                .buttonStyle(.link).font(.caption).lineLimit(1).fixedSize()
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
            }
            .padding(.bottom, 4)
        }
    }
}
