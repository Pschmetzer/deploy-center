// Deploy Center — The command palette (⌘K): every action and project in one search field.
// Nothing here starts a deploy or a rollback by itself: both end in the same question the window
// asks, and a deploy then takes the usual wait before it starts (Settings → Deploy).

import SwiftUI
import AppKit
import Carbon.HIToolbox

// MARK: - Fuzzy matching (pure, tested in tests/app-tests.swift)

/// Lower case and without accents, so "Über" is found with "uber" and "ub".
func paletteFold(_ s: String) -> String {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
}

private nonisolated(unsafe) let paletteFolds = NSCache<NSString, NSString>()   // NSCache is thread-safe
/// Folded once per string: the palette scores every entry again at every keystroke.
private func foldedOnce(_ s: String) -> String {
    if let hit = paletteFolds.object(forKey: s as NSString) { return hit as String }
    let folded = paletteFold(s)
    paletteFolds.setObject(folded as NSString, forKey: s as NSString)
    return folded
}

/// How far a key moves the highlight (Home and End: past any list); nil when it is not a movement key.
/// ⌃N and ⌃P go by the letter, so they work on every keyboard layout.
func paletteStep(code: Int, chars: String?, control: Bool) -> Int? {
    if control { return chars == "n" ? 1 : chars == "p" ? -1 : nil }
    switch code {
    case kVK_DownArrow: return 1
    case kVK_UpArrow: return -1
    case kVK_PageDown: return 8
    case kVK_PageUp: return -8
    case kVK_End: return 1_000_000
    case kVK_Home: return -1_000_000
    default: return nil
    }
}

/// How well `query` matches `text`: nil when not every letter of the query is in the text in order.
/// Higher is better. Spaces in the query only separate words; each word found as a whole counts extra,
/// and letters at the start of a word or right after the previous match count more than letters
/// somewhere in the middle. Shorter texts win a tie.
func fuzzyScore(_ query: String, _ text: String) -> Int? {
    let words = foldedOnce(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
    let q = Array(words.joined())
    guard !q.isEmpty else { return 0 }
    let t = Array(foldedOnce(text))
    var score = 0, qi = 0, prev = -2
    for (ti, c) in t.enumerated() where qi < q.count && c == q[qi] {
        var s = 1
        if ti == prev + 1 { s += 5 }                                                   // one run
        if ti == 0 { s += 10 } else if !t[ti - 1].isLetter && !t[ti - 1].isNumber { s += 7 }   // a word starts
        score += s; prev = ti; qi += 1
    }
    guard qi == q.count else { return nil }
    let folded = String(t)
    for w in words where folded.contains(w) { score += 4 * w.count }
    // A word that starts a word of the text ("api" in "shop-api") beats the same letters inside one.
    let starts = folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    for w in words where starts.contains(where: { $0.hasPrefix(w) }) { score += 3 * w.count }
    if folded.hasPrefix(words.joined(separator: " ")) { score += 15 }
    return score * 10 - min(t.count, 99)
}

/// The order of the palette's lines, as ids. Without a query: the recent ones first (newest first),
/// then the rest as given. With a query: only what matches, best first, recent ones a little ahead.
/// `texts` are what an entry may be found by (its title, the other language).
func paletteOrder(query: String, entries: [(id: String, texts: [String])], recent: [String]) -> [String] {
    let known = Set(entries.map(\.id))
    let trimmed = query.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty {
        let first = recent.filter { known.contains($0) }
        let firstSet = Set(first)
        var seen = Set<String>()
        return first.filter { seen.insert($0).inserted } + entries.map(\.id).filter { !firstSet.contains($0) }
    }
    var scored: [(id: String, score: Int, index: Int)] = []
    for (n, e) in entries.enumerated() {
        guard let best = e.texts.compactMap({ fuzzyScore(trimmed, $0) }).max() else { continue }
        let bonus = recent.firstIndex(of: e.id).map { max(0, 8 - $0) * 15 } ?? 0
        scored.append((e.id, best + bonus, n))
    }
    return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }.map(\.id)
}

// MARK: - Commands

enum PaletteAction: String, CaseIterable {
    case deployChanged, reload, stopAll, journal, settings, costs, logSearch
    case selectChanged, clearSelection, toggleFilter, showAll, demoMode, failedOnly
    case connectPlatform, shortcuts, firstStart, sampleProjects, previewLinks, previewsList, reviewQueue, dora, depsDrift, staleBranches, ciHealth, unreleased, pageWeight, linkCheck, repoCheck, clearRecent, askState
    case repeatRun, pauseHour, pauseTomorrow, resumeUpdates, saveSelectionSet, handover
}
extension PaletteAction {
    /// Only shortcuts the menus and the window really have.
    var shortcut: String? {
        switch self {
        case .reload: return "⌘R"
        case .settings: return "⌘,"
        case .failedOnly: return "⌥⌘F"
        case .demoMode: return "⇧⌘D"
        default: return nil
        }
    }
}
enum PaletteVerb: String, CaseIterable {
    case deploy, log, open, dashboard, rollback, notes, preview, pin, hide, show, stop
    case fix, checkSite, summary, repo, compare, window
    /// What the person may type, in both languages: an English verb also works on a German Mac.
    var words: (en: String, de: String) {
        switch self {
        case .deploy: return ("deploy", "deployen")
        case .log: return ("log", "Log")
        case .open: return ("open", "öffnen")
        case .dashboard: return ("dashboard", "Dashboard")
        case .rollback: return ("rollback", "zurückrollen")
        case .notes: return ("notes", "Notiz")
        case .preview: return ("preview deploy", "Vorschau-Deploy")
        case .pin: return ("pin", "anheften")
        case .hide: return ("hide", "ausblenden")
        case .show: return ("show", "zeigen")
        case .stop: return ("stop", "abbrechen")
        case .fix: return ("fix with Claude", "Mit Claude beheben")
        case .checkSite: return ("check site", "Seite prüfen")
        case .summary: return ("copy summary", "Zusammenfassung kopieren")
        case .repo: return ("open repo", "Repo öffnen")
        case .compare: return ("compare", "Vergleich")
        case .window: return ("own window", "eigenes Fenster")
        }
    }
    /// Asks first, in the same words as the window.
    var asks: Bool { self == .deploy || self == .rollback || self == .preview }
}

struct PaletteCommand: Identifiable {
    enum Kind { case action(PaletteAction), project(PaletteVerb, Item), search(String), video(String), selectionSet(String), settingsTab(SettingsTab), platformTab(String), deployRepo(String) }
    let id: String
    let title: String
    let detail: String?
    let symbol: String
    let texts: [String]
    let kind: Kind
    /// The menu shortcut that does the same, shown beside the line so it is learnt on the way.
    var shortcut: String? = nil
}

@MainActor
enum PaletteCommands {
    static let recentKey = "paletteRecent"
    static var recent: [String] { UserDefaults.standard.stringArray(forKey: recentKey) ?? [] }
    static func remember(_ id: String) {
        UserDefaults.standard.set(Array(([id] + recent.filter { $0 != id }).prefix(8)), forKey: recentKey)
    }

    /// " (Vercel 5, Render 2)" when what waits is spread: "deploy all" reaches past the tab on screen.
    static func waitingSplit(_ store: Store) -> String {
        let per = Platform.allCases.map { (name: $0.rawValue, n: store.waiting(for: [$0]).projects) }.filter { $0.n > 0 }
        return per.count > 1 ? " (" + per.map { "\($0.name) \($0.n)" }.joined(separator: ", ") + ")" : ""
    }

    static func all(_ store: Store) -> [PaletteCommand] {
        var out: [PaletteCommand] = []
        func add(_ a: PaletteAction, _ en: String, _ de: String, _ symbol: String, detail: String? = nil) {
            out.append(PaletteCommand(id: "action." + a.rawValue, title: L(en, de), detail: detail, symbol: symbol, texts: [en, de], kind: .action(a), shortcut: a.shortcut))
        }
        let w = store.waiting
        // Observer mode (Settings → Team): like the window, nothing that deploys or rolls back.
        let looksOnly = store.observer
        if !looksOnly { add(.deployChanged, "Deploy all changed …", "Alles mit Änderungen deployen …", "paperplane.fill",
            detail: w.projects > 0 ? (w.projects == 1 ? L("1 waiting", "1 wartet") : L("\(w.projects) waiting", "\(w.projects) warten")) + waitingSplit(store) : L("nothing waits", "nichts wartet")) }
        add(.reload, "Reload", "Neu laden", "arrow.clockwise")
        if !looksOnly && !store.selectedKeys.isEmpty { add(.saveSelectionSet, "Save the ticked projects as a set …", "Angehakte Projekte als Auswahl speichern …", "checklist") }
        if !looksOnly {
            for set in SelectionSets.load() {
                let names = set.keys.count == 1 ? L("1 project", "1 Projekt") : L("\(set.keys.count) projects", "\(set.keys.count) Projekte")
                out.append(PaletteCommand(id: "set|" + set.name, title: L("Selection: ", "Auswahl: ") + set.name, detail: names, symbol: "checklist.checked",
                                          texts: ["Selection \(set.name)", "Auswahl \(set.name)", "select \(set.name)"], kind: .selectionSet(set.name)))
            }
        }
        if !looksOnly && !RunMemory.last.isEmpty { add(.repeatRun, "Repeat the last deploy run …", "Letzten Deploy-Lauf wiederholen …", "repeat") }
        add(.handover, "Handover …", "Übergabe …", "person.line.dotted.person")
        if RefreshPause.active { add(.resumeUpdates, "Resume updating", "Aktualisierung fortsetzen", "play.circle") }
        else {
            add(.pauseHour, "Pause updating for an hour", "Aktualisierung eine Stunde pausieren", "pause.circle")
            add(.pauseTomorrow, "Pause updating until tomorrow", "Aktualisierung bis morgen pausieren", "moon.circle")
        }
        let active = store.allItems.filter { $0.state.isActive }.count
        if !looksOnly && active > 0 { add(.stopAll, "Stop all …", "Alles abbrechen …", "stop.circle", detail: active == 1 ? L("1 running", "1 läuft") : L("\(active) running", "\(active) laufen")) }
        add(.journal, "Open journal (deploy history)", "Journal öffnen (Deploy-Verlauf)", "clock.arrow.circlepath")
        add(.settings, "Settings", "Einstellungen", "gear")
        add(.costs, "Costs", "Kosten", "dollarsign.circle")
        // The list's own count of failures, so it is not offered while the list shows none.
        if store.failedCount() > 0 {
            add(.logSearch, "Search the logs of failed projects", "Logs fehlgeschlagener Projekte durchsuchen", "text.magnifyingglass")
        }
        add(.askState, "Ask Claude about the state (why does it wait?)", "Claude nach dem Stand fragen (warum wartet es?)", "questionmark.bubble")
        if !looksOnly && w.projects > 0 { add(.selectChanged, "Tick all changed (\(w.projects))", "Alle mit Änderungen anhaken (\(w.projects))", "checkmark.circle") }
        if store.items.values.contains(where: { $0.contains { $0.selected } }) {
            add(.clearSelection, "Clear the selection", "Auswahl leeren", "circle")
        }
        add(.toggleFilter, "Changed only (on/off)", "Nur mit Änderungen (an/aus)", "line.3.horizontal.decrease.circle")
        add(.failedOnly, "Failed only (on/off)", "Nur Fehlgeschlagene (an/aus)", "xmark.octagon")
        // Searches the person saved next to the search field: one line each, running one only fills the search box.
        for q in SavedSearches.parse(UserDefaults.standard.string(forKey: "savedSearches") ?? "") {
            out.append(PaletteCommand(id: "search." + q, title: L("Search: ", "Suche: ") + q, detail: nil, symbol: "bookmark", texts: [q, "search", "suche"], kind: .search(q)))
        }
        out += VideoProject.paletteCommands()
        out += navigation(store)
        if !looksOnly { out += repoTargets(store) }
        add(.previewLinks, "Copy preview links (Markdown)", "Vorschau-Links kopieren (Markdown)", "link")
        add(.previewsList, "Show all previews …", "Alle Vorschauen anzeigen …", "list.bullet.rectangle")
        add(.reviewQueue, "Copy the review queue (Markdown)", "Review-Liste kopieren (Markdown)", "checklist")
        add(.dora, "Copy the DORA metrics (Markdown)", "DORA-Kennzahlen kopieren (Markdown)", "gauge")
        add(.depsDrift, "Copy the dependency drift (Markdown)", "Abhängigkeits-Drift kopieren (Markdown)", "shippingbox")
        add(.linkCheck, "Copy broken links of the sites (Markdown)", "Kaputte Links der Seiten kopieren (Markdown)", "link.badge.plus")
        add(.pageWeight, "Measure the page weight of the sites", "Seitengewicht der Seiten messen", "scalemass")
        add(.unreleased, "Copy what is unreleased (Markdown)", "Unveröffentlichtes kopieren (Markdown)", "tag")
        add(.ciHealth, "Copy the CI health (Markdown)", "CI-Zustand kopieren (Markdown)", "stethoscope")
        add(.repoCheck, "Check the repos and copy the result (Markdown)", "Repos prüfen und das Ergebnis kopieren (Markdown)", "checkmark.shield")
        add(.staleBranches, "Copy branches to clean up (Markdown)", "Aufzuräumende Branches kopieren (Markdown)", "arrow.triangle.branch")
        add(.connectPlatform, "Connect a platform …", "Plattform verbinden …", "link.badge.plus")
        add(.shortcuts, "Keyboard shortcuts", "Tastenkürzel", "keyboard")
        add(.firstStart, "Show the first-start guide", "Erststart-Anleitung zeigen", "sparkles")
        add(.sampleProjects, "Try with sample projects", "Mit Beispielprojekten ausprobieren", "shippingbox")
        add(.showAll, "Show all platforms", "Alle Plattformen zeigen", "square.grid.2x2")
        if !recent.isEmpty { add(.clearRecent, "Clear the “Recent” list", "Liste „Zuletzt“ leeren", "trash") }
        add(.demoMode, Demo.on ? "Turn off demo mode" : "Turn on demo mode", Demo.on ? "Demo-Modus ausschalten" : "Demo-Modus einschalten", "theatermasks")

        // Only platforms with a tab: a switched-off one may still have its old list in memory.
        let projects = store.enabledProviders.compactMap(\.platform).flatMap { store.items[$0] ?? [] }.filter { !store.isHidden($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // The same name on two platforms: the platform goes into the title, so the lines differ.
        var seen: [String: Int] = [:]
        for i in projects { seen[Demo.mask(i.name).lowercased(), default: 0] += 1 }
        for i in projects {
            // In demo mode only the stand-in is searchable: typing a real name must not reveal it.
            let masked = Demo.mask(i.name)
            let name = (seen[masked.lowercased()] ?? 0) > 1 ? masked + " (\(i.platform.rawValue))" : masked
            let waiting = i.hasNewCommits && i.deployable ? Row.waitingText(i) : nil
            let detail = [i.platform.rawValue, waiting].compactMap { $0 }.joined(separator: " · ")
            let info = store.provider(i.platform)   // unknown platform info: offered, as before
            for v in PaletteVerb.allCases {
                switch v {
                case .preview:
                    guard i.deployable && !i.state.isActive && !looksOnly && store.provider(i.platform)?.caps.preview == true else { continue }
                case .deploy: guard i.deployable && !i.state.isActive && !looksOnly else { continue }
                case .rollback: guard (info?.caps.rollback ?? true) && i.deployable && !i.state.isActive && !looksOnly else { continue }
                case .open: guard i.link.flatMap({ URL(string: $0) }) != nil else { continue }
                case .dashboard: guard i.platform == .vercel || i.dashboardURL != nil else { continue }
                case .show: continue   // only for hidden projects, below
                case .stop: guard i.state.isActive && !looksOnly else { continue }
                case .log: guard info?.caps.logs ?? true else { continue }
                case .notes, .pin, .hide, .summary: break
                case .fix: guard store.canFixWithClaude(i) else { continue }
                case .checkSite: guard i.link.flatMap({ URL(string: $0) }) != nil else { continue }
                case .repo: guard i.repo != nil && !Demo.on else { continue }
                case .compare: guard i.compareURL != nil && !Demo.on else { continue }
                case .window: guard i.repo != nil else { continue }
                }
                let words = v.words
                let symbol: String
                switch v {
                case .deploy: symbol = "paperplane"
                case .log: symbol = "doc.text"
                case .open: symbol = "safari"
                case .dashboard: symbol = "rectangle.on.rectangle"
                case .rollback: symbol = "arrow.uturn.backward"
                case .notes: symbol = "note.text"
                case .preview: symbol = "eye"
                case .pin: symbol = store.isPinned(i) ? "pin.slash" : "pin"
                case .hide: symbol = "eye.slash"
                case .show: symbol = "eye"
                case .stop: symbol = "stop.circle"
                case .fix: symbol = "wand.and.stars"
                case .checkSite: symbol = "checkmark.seal"
                case .summary: symbol = "doc.on.clipboard"
                case .repo: symbol = "chevron.left.forwardslash.chevron.right"
                case .compare: symbol = "arrow.triangle.branch"
                case .window: symbol = "macwindow"
                }
                let title = v == .pin && store.isPinned(i) ? L("unpin", "nicht mehr anheften") : L(words.en, words.de)
                out.append(PaletteCommand(id: v.rawValue + "|" + Store.key(i), title: title + " " + name,
                                          detail: detail, symbol: symbol,
                                          texts: ["\(words.en) \(name)", "\(words.de) \(name)"] + PaletteAlias.texts(note: store.note(i), words.en, words.de),
                                          kind: .project(v, i)))
            }
        }
        // Hidden projects can be found too, with one command: show them again.
        for i in Platform.allCases.flatMap({ store.items[$0] ?? [] }) where store.isHidden(i) {
            let name = Demo.mask(i.name), w = PaletteVerb.show.words
            out.append(PaletteCommand(id: "show|" + Store.key(i), title: L(w.en, w.de) + " " + name,
                                      detail: i.platform.rawValue + " · " + L("hidden", "ausgeblendet"), symbol: "eye",
                                      texts: ["\(w.en) \(name)", "\(w.de) \(name)"], kind: .project(.show, i)))
        }
        return out
    }

    /// "Settings: Claude" opens that tab; "Tab: Render" shows that platform in the window.
    static func navigation(_ store: Store) -> [PaletteCommand] {
        var out = SettingsTab.allCases.map { tab in
            PaletteCommand(id: "settings." + tab.rawValue, title: L("Settings: ", "Einstellungen: ") + tab.title, detail: nil, symbol: "gearshape",
                           texts: ["Settings: " + tab.title, "Einstellungen: " + tab.title, "settings \(tab.rawValue)"], kind: .settingsTab(tab))
        }
        let platforms = store.enabledProviders.filter { $0.platform != nil }
        if platforms.count > 1 {
            out += platforms.map { p in
                PaletteCommand(id: "tab." + p.id, title: L("Tab: ", "Tab: ") + p.label, detail: nil, symbol: "rectangle.topthird.inset.filled",
                               texts: ["Tab " + p.label, "show tab \(p.label)", "Tab \(p.label) zeigen"], kind: .platformTab(p.id))
            }
        }
        return out
    }

    /// "Deploy repo acme/shop …": a repo with two projects or more that have something waiting.
    static func repoTargets(_ store: Store) -> [PaletteCommand] {
        let byRepo = Dictionary(grouping: store.enabledProviders.compactMap(\.platform).flatMap { store.items[$0] ?? [] }
            .filter { $0.hasNewCommits && $0.deployable && !$0.state.isActive && !store.isHidden($0) }, by: { $0.repo ?? "" })
        return byRepo.filter { !$0.key.isEmpty && $0.value.count > 1 }.sorted { $0.key < $1.key }.map { repo, items in
            let name = Demo.mask(repo)
            return PaletteCommand(id: "repo." + repo, title: L("Deploy repo \(name) …", "Repo \(name) deployen …"),
                                  detail: L("\(items.count) projects wait", "\(items.count) Projekte warten"), symbol: "paperplane",
                                  texts: ["deploy repo " + name, "Repo \(name) deployen"], kind: .deployRepo(repo))
        }
    }

    /// ⇧↩ on a "deploy" line runs its "preview deploy" line instead: nil where no preview is offered. Pure.
    static func previewTwin(of cmd: PaletteCommand, in all: [PaletteCommand]) -> PaletteCommand? {
        guard case .project(.deploy, let item) = cmd.kind else { return nil }
        let id = PaletteVerb.preview.rawValue + "|" + Store.key(item)
        return all.first { $0.id == id }
    }

    /// Hidden projects that would match: the palette says they exist instead of "nothing found".
    static func hiddenMatches(_ store: Store, _ query: String) -> Int {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return 0 }
        let words = q.split(separator: " ").map(String.init)
        return Platform.allCases.flatMap { store.items[$0] ?? [] }.filter { i in
            store.isHidden(i) && words.contains { Demo.mask(i.name).localizedCaseInsensitiveContains($0) }
        }.count
    }
}

// MARK: - The panel

struct CommandPalette: View {
    /// Not observed: a store poll while the palette is open must not rebuild every line. The lines are
    /// read once on opening (and again when demo mode switches); `runChosen` reads the row as it is
    /// then and checks again whether it may deploy.
    let store: Store
    let choose: (PaletteCommand) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("demoMode") private var demoMode = false
    @State private var query = ""
    @State private var selection: String?
    @State private var monitor: Any?
    @FocusState private var focused: Bool
    /// Every line, built once; and what the query makes of it, built once per query.
    @State private var commands: [PaletteCommand] = []
    @State private var ordered: (shown: [PaletteCommand], total: Int, recent: Int) = ([], 0, 0)
    @Environment(\.openSettings) private var openSettings

    /// The window the palette sits in: its arrow keys and Esc are taken there only.
    @State private var home = WindowBox()
    /// Lines shown at most; the rest is found by typing more.
    static let limit = 60

    /// The lines for a query, and how many of them are recent ones (only without a query).
    static func order(_ all: [PaletteCommand], query: String, recent: [String]) -> (shown: [PaletteCommand], total: Int, recent: Int) {
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let order = paletteOrder(query: query, entries: all.map { ($0.id, $0.texts) }, recent: recent)
        var recentCount = 0
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            recentCount = Set(recent.filter { byId[$0] != nil }).count
        }
        return (order.prefix(limit).compactMap { byId[$0] }, order.count, recentCount)
    }
    private var results: [PaletteCommand] { ordered.shown }

    private func rebuild() {
        commands = PaletteCommands.all(store)
        reorder()
    }
    @discardableResult private func reorder() -> Int {
        let o = Self.order(commands, query: query, recent: PaletteCommands.recent)
        ordered = o
        return o.total
    }

    var body: some View {
        let o = ordered
        let shown = o.shown, more = o.total - o.shown.count
        let current = shown.first { $0.id == selection } ?? shown.first
        let recent = o.recent
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(L("Type a command or a project", "Befehl oder Projekt eingeben"), text: $query)
                    .textFieldStyle(.plain).font(.title3)
                    .focused($focused)
                    .onSubmit { if let current { run(current) } }
                    .accessibilityLabel(L("Command palette search", "Suche in der Befehlspalette"))
                    .accessibilityHint(L("Up and down arrows choose, Return runs, Escape closes",
                                         "Pfeil hoch und runter wählt, Return führt aus, Escape schließt"))
            }
            .padding(12)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // Not before the lines are read (the first frame): there is always something.
                        if shown.isEmpty && !commands.isEmpty {
                            Text(L("Nothing found", "Nichts gefunden")).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.top, 12)
                            // The text may be a word from a project name or a commit: hand it to the list's search.
                            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !q.isEmpty {
                                Button(L("Search the list for “\(q)”", "Liste nach „\(q)“ durchsuchen")) {
                                    PaletteCenter.shared.searchRequest = (PaletteCenter.shared.searchRequest.n + 1, q)
                                    dismiss()
                                }
                                .buttonStyle(.link).padding(.horizontal, 12).padding(.vertical, 4)
                                // A commit or "#42": is it live yet? (deploys is-live, IsLive.swift)
                                if IsLiveReport.askable(q) {
                                    Button(L("Is “\(q)” live yet?", "Ist „\(q)“ schon live?")) {
                                        Task { await IsLiveReport.ask(store, q) }
                                        dismiss()
                                    }
                                    .buttonStyle(.link).padding(.horizontal, 12).padding(.vertical, 4)
                                }
                                if IsLiveReport.isPullRequest(q) {
                                    Button(L("Copy the way of “\(q)” (opened, merged, live)", "Den Weg von „\(q)“ kopieren (geöffnet, gemergt, live)")) {
                                        Task { await IsLiveReport.copyWay(store, q) }
                                        dismiss()
                                    }
                                    .buttonStyle(.link).padding(.horizontal, 12).padding(.vertical, 4)
                                }
                            }
                            let hidden = PaletteCommands.hiddenMatches(store, query)
                            if hidden > 0 {
                                Button(L("\(plural(hidden, "hidden project matches", "hidden projects match")) – open Settings",
                                         "\(plural(hidden, "ausgeblendetes Projekt passt", "ausgeblendete Projekte passen")) – Einstellungen öffnen")) {
                                    // Hidden projects are on the Projects tab.
                                    SettingsNav.prepare(.projects)
                                    dismiss(); NSApp.activate(ignoringOtherApps: true); openSettings()
                                }
                                .buttonStyle(.link).padding(.horizontal, 12).padding(.vertical, 4)
                            }
                        }
                        ForEach(Array(shown.enumerated()), id: \.element.id) { n, cmd in
                            if n == 0 && recent > 0 { header(L("Recent", "Zuletzt")) }
                            if n == recent && recent > 0 { header(L("All", "Alle")) }
                            row(cmd, selected: cmd.id == current?.id).id(cmd.id)
                                // Return runs what the pointer is on.
                                .onHover { if $0 { selection = cmd.id } }
                        }
                        if more > 0 {
                            Text(L("\(more) more – type to narrow down", "\(more) weitere – tippen, um einzugrenzen"))
                                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 6)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onChange(of: selection) { _, id in if let id { proxy.scrollTo(id) } }
            }
            .frame(height: 340)
            Divider()
            Text(L("↑ ↓ choose · ↩ run · ⇧↩ preview deploy · esc close", "↑ ↓ wählen · ↩ ausführen · ⇧↩ Vorschau-Deploy · esc schließen"))
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 6)
                .accessibilityHidden(true)
        }
        .frame(width: 540)
        .background(WindowReader { home.window = $0 })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Command palette", "Befehlspalette"))
        .onAppear {
            query = PaletteCenter.shared.prefill; PaletteCenter.shared.prefill = ""
            rebuild()
            focused = true
            let home = self.home
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                // Keys in another window (Settings, say) are not the palette's.
                guard let w = home.window, e.window === w else { return e }
                // An input method (Japanese, Chinese ...) is composing: Return and the arrows are its.
                if let tv = w.firstResponder as? NSTextView, tv.hasMarkedText() { return e }
                let code = Int(e.keyCode), chars = e.charactersIgnoringModifiers, control = e.modifierFlags.contains(.control)
                let shift = e.modifierFlags.contains(.shift)
                let handled = MainActor.assumeIsolated { key(code, chars: chars, control: control, shift: shift) }
                return handled ? nil : e
            }
        }
        .onDisappear { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        .onChange(of: query) { _, q in
            let n = reorder(); selection = results.first?.id
            // Said aloud: the list changes under the field, where VoiceOver would not notice.
            if !q.trimmingCharacters(in: .whitespaces).isEmpty {
                NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                     userInfo: [.announcement: n == 0 ? L("No results", "Keine Treffer") : L("\(n) results", "\(n) Treffer"),
                                                .priority: NSAccessibilityPriorityLevel.low.rawValue])
            }
        }
        // Demo mode switched while open (⇧⌘D): real names must not stay on screen or be searchable.
        .onChange(of: demoMode) { _, _ in rebuild() }
    }

    private func header(_ s: String) -> some View {
        Text(s).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ cmd: PaletteCommand, selected: Bool) -> some View {
        Button { run(cmd) } label: {
            HStack(spacing: 10) {
                Image(systemName: cmd.symbol).frame(width: 18).foregroundStyle(selected ? Color.white : Color.secondary).accessibilityHidden(true)
                Text(cmd.title).lineLimit(1)
                if case .project(let v, _) = cmd.kind, v.asks {
                    Text(L("asks first", "fragt vorher")).font(.caption2)
                        .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                }
                Spacer()
                if let d = cmd.detail { Text(d).font(.caption).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary).lineLimit(1) }
                if let k = cmd.shortcut { Text(k).font(.caption.monospaced()).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary) }
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .accessibilityLabel(cmd.title + (cmd.detail.map { ", " + $0 } ?? ""))
        .accessibilityHint(Self.isAsking(cmd) ? Self.asksHint : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private static var asksHint: String { L("Asks before anything starts", "Fragt, bevor etwas startet") }

    /// What VoiceOver is told when ↑/↓ move: the focus stays in the search field, so the row is not read by itself.
    static func announcement(_ cmd: PaletteCommand) -> String {
        [cmd.title, cmd.detail, isAsking(cmd) ? asksHint : nil].compactMap { $0 }.joined(separator: ", ")
    }

    private static func isAsking(_ cmd: PaletteCommand) -> Bool {
        if case .project(let v, _) = cmd.kind { return v.asks }
        if case .action(.deployChanged) = cmd.kind { return true }
        if case .deployRepo = cmd.kind { return true }
        return false
    }

    /// ↑ ↓ move the selection, Esc closes; everything else goes to the search field.
    private func key(_ code: Int, chars: String?, control: Bool, shift: Bool) -> Bool {
        if code == kVK_Escape { dismiss(); return true }
        if shift && (code == kVK_Return || code == kVK_ANSI_KeypadEnter) {
            guard let current = results.first(where: { $0.id == selection }) ?? results.first,
                  case .project(.deploy, _) = current.kind else { return false }
            // Without a preview on offer the key does nothing: it must never fall through to the live deploy.
            if let preview = PaletteCommands.previewTwin(of: current, in: commands) { run(preview) }
            return true
        }
        guard let step = paletteStep(code: code, chars: chars, control: control) else { return false }
        move(step)
        return true
    }

    private func move(_ by: Int) {
        let shown = results
        guard !shown.isEmpty else { return }
        let at = shown.firstIndex { $0.id == selection } ?? 0
        let next = shown[max(0, min(shown.count - 1, at + by))]
        selection = next.id
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: Self.announcement(next), .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func run(_ cmd: PaletteCommand) {
        PaletteCommands.remember(cmd.id)
        choose(cmd)
    }
}

/// "Costs" from the palette before any cost data was read; with data the palette opens `CostsSheet`,
/// which also ranks the projects.
struct PaletteCosts: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("Costs", "Kosten")).font(.headline)
                Spacer()
                Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(12)
            Divider()
            Text(L("No cost data yet. Costs come from Vercel's billing data and are read once an hour.",
                   "Noch keine Kostendaten. Die Kosten kommen aus Vercels Abrechnung und werden stündlich gelesen."))
                .foregroundStyle(.secondary).padding(16)
        }
        .frame(width: 560)
    }
}

/// A weak hold on a window, for closures that must not keep it alive.
final class WindowBox { weak var window: NSWindow? }

/// Hands over the window a view sits in, once it has one.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void
    final class Probe: NSView {
        var found: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); found?(window) }
    }
    func makeNSView(context: Context) -> NSView { let p = Probe(); p.found = found; return p }
    func updateNSView(_ v: NSView, context: Context) {}
}

// MARK: - The hook in the main window

extension View {
    /// ⌘K and everything the palette leads to (its own sheets and questions).
    func commandPalette(store: Store) -> some View { modifier(CommandPaletteHost(store: store)) }
}

/// Asks the open window to show the palette; used by the global hot key.
@MainActor
final class PaletteCenter: ObservableObject {
    static let shared = PaletteCenter()
    @Published var requests = 0
    /// Bumped by the palette's "Changed only (on/off)": the window flips its filter.
    @Published var filterToggles = 0
    @Published var failedToggles = 0
    /// Window-level things the palette asks for ("connect", "shortcuts", "firstStart", "sample"); the counter makes repeats fire.
    @Published var windowRequest: (n: Int, kind: String) = (0, "")
    /// Text the next palette opens with (a hit of the main search that is an action).
    var prefill = ""
    func ask(_ kind: String) { windowRequest = (windowRequest.n + 1, kind) }
    /// The ticks "Deploy repo …" replaced, for the window to restore when its question is closed without a deploy.
    var ticksBeforeQuestion: TickMemory?
    /// A saved search the palette asks the window to put into its search box (a counter makes equal texts fire again).
    @Published var searchRequest: (n: Int, text: String) = (0, "")
    /// Main windows on screen that can show the palette.
    var hosts = 0
    /// Set when there was no window: the next one to appear opens the palette.
    var pendingOpen = false
    /// The main windows (each host adds its own), and the one a request is for: only that one opens it.
    private var windows: [WindowBox] = []
    private(set) weak var target: NSWindow?

    func register(_ w: NSWindow?) {
        windows.removeAll { $0.window == nil }
        guard let w, !windows.contains(where: { $0.window === w }) else { return }
        let b = WindowBox(); b.window = w; windows.append(b)
    }

    /// ⌘K in the menu: the palette in the window in front.
    func open(in w: NSWindow?) { target = w; requests += 1 }

    func summon() {
        NSApp.activate(ignoringOtherApps: true)
        if hosts > 0 {
            // A main window (never Settings): the one in front, else any on screen or in the Dock.
            let mains = windows.compactMap(\.window)
            let w = mains.first { $0.isKeyWindow } ?? mains.first { $0.isMainWindow }
                ?? mains.first { $0.isVisible || $0.isMiniaturized }
            if let w {
                if w.isMiniaturized { w.deminiaturize(nil) }
                w.makeKeyAndOrderFront(nil)
            }
            target = w
            requests += 1
        } else if let u = URL(string: "deploycenter://palette") {
            // Opening the app's own link makes SwiftUI open a window; it never starts anything.
            pendingOpen = true
            NSWorkspace.shared.open(u)
        }
    }
}

struct CommandPaletteHost: ViewModifier {
    @ObservedObject var store: Store
    @ObservedObject private var center = PaletteCenter.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    /// Settings → Deploy: ask before one project goes live (on by default).
    @AppStorage("confirmSingleDeploy") private var confirmSingle = true
    @State private var showing = false
    @State private var chosen: PaletteCommand?
    @State private var sheet: PaletteSheet?
    @State private var deployItem: Item?
    @State private var unchangedItem: Item?
    @State private var rollbackItem: Item?
    @State private var noteItem: Item?
    @State private var noteText = ""
    @State private var previewItem: Item?
    @State private var stopping = false
    @State private var stopItem: Item?
    @State private var savingSet = false
    @State private var setName = ""
    /// A line from a `deploycenter://log?…&line=N` link, marked when that log opens.
    @State private var logLine: Int?

    enum PaletteSheet: Identifiable {
        case log(Item), journal, costs, logSearch
        var id: String {
            switch self { case .log(let i): return "log|\(i.platform.cli)/\(i.id)"; case .journal: return "journal"; case .costs: return "costs"; case .logSearch: return "logsearch" }
        }
    }

    /// This host's window, so a request for another main window leaves this one alone.
    @State private var home = WindowBox()
    /// One of the palette's own sheets or questions is up: a second sheet would not show.
    private var busy: Bool { showing || sheet != nil || deployItem != nil || unchangedItem != nil || rollbackItem != nil || noteItem != nil || savingSet }

    func body(content: Content) -> some View {
        content
            // ⌘K is in the View menu (`WindowCommands`), which asks `PaletteCenter.open(in:)`.
            .background(WindowReader { w in home.window = w; center.register(w) })
            .sheet(isPresented: $showing, onDismiss: runChosen) {
                CommandPalette(store: store) { cmd in chosen = cmd; showing = false }
            }
            .sheet(item: $sheet) { s in
                switch s {
                case .log(let i): BuildLog(store: store, item: i, line: logLine)
                case .journal: JournalView(costs: store.costs)
                case .logSearch: LogSearchView(store: store)
                case .costs: if let c = store.costs { CostsSheet(costs: c) } else { PaletteCosts() }
                }
            }
            .modifier(PaletteQuestions(store: store, deployItem: $deployItem, unchangedItem: $unchangedItem,
                                       rollbackItem: $rollbackItem, noteItem: $noteItem, noteText: $noteText))
            .alert(L("Save the selection", "Auswahl speichern"), isPresented: $savingSet) {
                TextField(L("e.g. Shop", "z. B. Shop"), text: $setName)
                Button(L("Cancel", "Abbrechen"), role: .cancel) { }
                Button(L("Save", "Speichern")) {
                    let ok = SelectionSets.save(name: setName, keys: store.selectedKeys)
                    store.show(Store.Toast(text: ok ? L("Saved: \(SelectionSets.clean(setName)). Find it in the palette as \"Selection\".", "Gespeichert: \(SelectionSets.clean(setName)). In der Palette unter „Auswahl“.")
                                           : L("Nothing saved: give it a name and tick at least one project.", "Nichts gespeichert: Name vergeben und mindestens ein Projekt anhaken."), ok: ok))
                }
            } message: {
                Text(L("The ticked projects, across all tabs, are kept under this name on this Mac. Ticking the set later does not deploy anything.",
                       "Die angehakten Projekte aller Tabs werden unter diesem Namen auf diesem Mac gemerkt. Das Anhaken später deployt nichts."))
            }
            .alert(L("Preview deploy?", "Vorschau-Deploy?"), isPresented: Binding(get: { previewItem != nil }, set: { if !$0 { previewItem = nil } })) {
                Button(L("Cancel", "Abbrechen"), role: .cancel) { previewItem = nil }
                Button(L("Build a preview", "Vorschau bauen")) { if let i = previewItem, !store.observer { store.arm(i, .palette); store.deployOne(i, preview: true) }; previewItem = nil }
            } message: {
                // The same line as in the deploy question: what such a build costs, about, when the week's builds tell.
                let cost = previewItem.map { i in Store.costNote(perBuild: [i.platform == .vercel ? store.costs?.perBuild(i.name) : nil],
                                                                 month: store.monthPace, budget: UserDefaults.standard.double(forKey: "monthlyBudget")) } ?? ""
                Text(L("\(Demo.mask(previewItem?.name ?? "")) gets a preview build. Production stays as it is; the build costs build minutes.",
                       "\(Demo.mask(previewItem?.name ?? "")) bekommt einen Vorschau-Build. Live bleibt, wie es ist; der Build kostet Build-Minuten.") + cost)
            }
            .alert(L("Stop this deploy?", "Diesen Deploy abbrechen?"), isPresented: Binding(get: { stopItem != nil }, set: { if !$0 { stopItem = nil } })) {
                Button(L("Keep running", "Weiterlaufen lassen"), role: .cancel) { stopItem = nil }
                Button(L("Stop", "Abbrechen"), role: .destructive) { if let i = stopItem, !store.observer { store.cancel(i) }; stopItem = nil }
            } message: {
                Text(L("\(Demo.mask(stopItem?.name ?? "")) is cancelled at the platform; the others keep running.",
                       "\(Demo.mask(stopItem?.name ?? "")) wird beim Anbieter abgebrochen; die anderen laufen weiter."))
            }
            .alert(L("Stop every deploy?", "Alle Deploys abbrechen?"), isPresented: $stopping) {
                Button(L("Keep running", "Weiterlaufen lassen"), role: .cancel) {}
                Button(L("Stop all", "Alles abbrechen"), role: .destructive) { store.cancelAll() }
            } message: {
                Text(L("Running builds are cancelled at the platform, queued ones do not start.",
                       "Laufende Builds werden beim Anbieter abgebrochen, wartende starten nicht."))
            }
            .onChange(of: center.requests) { _, _ in
                guard !busy, center.target == nil || center.target === home.window else { return }
                showing = true
            }
            // From a failure's notification: the log, or the rollback question (never the rollback itself).
            .onChange(of: store.pendingLog, initial: true) { _, k in
                guard let k else { return }
                store.pendingLog = nil
                let ln = store.pendingLogLine
                store.pendingLogLine = nil
                if let i = store.itemNamed(key: k) { logLine = ln; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { sheet = .log(i) } }
            }
            .onChange(of: store.pendingRollback, initial: true) { _, k in
                guard let k else { return }
                store.pendingRollback = nil
                if let i = store.itemNamed(key: k), i.deployable, !i.state.isActive, !store.observer {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { rollbackItem = i }
                }
            }
            .onAppear {
                center.hosts += 1
                GlobalHotKey.palette.update()
                if center.pendingOpen { center.pendingOpen = false; showing = true }
            }
            .onDisappear { center.hosts = max(0, center.hosts - 1) }
    }

    /// A command that does nothing says why, instead of closing the palette in silence.
    private func refuse(_ i: Item?) {
        let text: String
        if store.observer { text = L("Observer mode: nothing is deployed from here.", "Beobachter-Modus: von hier wird nichts deployt.") }
        else if let i, i.state.isActive { text = L("\(Demo.mask(i.name)) is already running.", "\(Demo.mask(i.name)) läuft bereits.") }
        else { text = L("This project cannot be deployed from here.", "Dieses Projekt lässt sich von hier nicht deployen.") }
        store.show(Store.Toast(text: text, ok: false))
    }

    /// After the palette is gone, so a sheet or question can take its place.
    private func runChosen() {
        guard let cmd = chosen else { return }
        chosen = nil
        switch cmd.kind {
        case .action(let a):
            switch a {
            case .deployChanged:
                guard !store.observer else { refuse(nil); return }
                // The window ticks everything with changes and asks "Put this live now?".
                if store.waiting.projects > 0 { store.pendingDeployAll = true }
                else { store.show(Store.Toast(text: store.liveDoubt() ?? L("Everything merged is live", "Alles Gemergte ist live"), ok: store.liveDoubt() == nil)) }
            case .reload: Task { await store.autoRefresh() }
            case .repeatRun: store.repeatLastRun()
            case .handover: Task { await HandoverWindow.show(store) }
            case .saveSelectionSet: setName = ""; savingSet = true
            case .pauseHour: store.pauseUpdating(untilTomorrow: false)
            case .pauseTomorrow: store.pauseUpdating(untilTomorrow: true)
            case .resumeUpdates: store.resumeUpdating()
            case .stopAll: stopping = true
            case .journal: sheet = .journal
            case .settings: NSApp.activate(ignoringOtherApps: true); openSettings()
            case .costs: sheet = .costs
            case .logSearch: sheet = .logSearch
            case .selectChanged:
                guard !store.observer else { refuse(nil); return }
                // Like ⌘A in the window: hidden projects stay out (Store.isWaiting).
                Platform.allCases.forEach { store.selectChanged($0) }
            case .clearSelection: Platform.allCases.forEach { store.clearSelection($0) }
            case .toggleFilter: PaletteCenter.shared.filterToggles += 1
            case .failedOnly: PaletteCenter.shared.failedToggles += 1
            case .showAll: UserDefaults.standard.set(true, forKey: "showAll")
            case .connectPlatform: PaletteCenter.shared.ask("connect")
            case .shortcuts: PaletteCenter.shared.ask("shortcuts")
            case .firstStart: PaletteCenter.shared.ask("firstStart")
            case .sampleProjects: PaletteCenter.shared.ask("sample")
            case .askState: ClaudeOpen.open(prompt: ClaudeQuestions.state(store.allItems.filter { !store.isHidden($0) }))
            case .clearRecent: UserDefaults.standard.removeObject(forKey: PaletteCommands.recentKey)
            case .previewLinks: Task { await PreviewLinks.copy(store) }
            case .previewsList: PaletteCenter.shared.ask("previews")
            case .reviewQueue: Task { await ReviewQueue.copy(store) }
            case .dora: Task { await DoraReport.copy(store) }
            case .depsDrift: Task { await DepsDrift.copy(store) }
            case .staleBranches: Task { await StaleBranches.copy(store) }
            case .ciHealth: Task { await CIHealth.copy(store) }
            case .unreleased: Task { await Unreleased.copy(store) }
            case .pageWeight: Task { await PageWeight.measure(store) }
            case .linkCheck: Task { await LinkCheck.copy(store) }
            case .repoCheck: Task { await RepoCheck.copy(store) }
            case .demoMode:
                let d = UserDefaults.standard
                d.set(!d.bool(forKey: "demoMode"), forKey: "demoMode")
            }
        case .video(let path): openWindow(id: "video", value: path)
        case .settingsTab(let tab):
            SettingsNav.prepare(tab)
            NSApp.activate(ignoringOtherApps: true); openSettings()
        case .deployRepo(let repo):
            guard !store.observer else { refuse(nil); return }
            // Only these get ticked, then the footer's own question, as for any tick. Platforms with a tab only,
            // like "deploy all": a ticked project on a switched-off one would deploy unseen.
            let keys = store.enabledProviders.compactMap(\.platform).flatMap { store.items[$0] ?? [] }
                .filter { $0.repo == repo && $0.hasNewCommits && $0.deployable && !$0.state.isActive && !store.isHidden($0) }.map(Store.key)
            guard !keys.isEmpty else {
                store.show(Store.Toast(text: L("Nothing to deploy in \(Demo.mask(repo)): its projects are up to date, running or hidden.",
                                               "In \(Demo.mask(repo)) gibt es nichts zu deployen: Die Projekte sind aktuell, laufen schon oder sind ausgeblendet."), ok: false))
                return
            }
            PaletteCenter.shared.ticksBeforeQuestion = store.tickMemory()
            Platform.allCases.forEach { store.clearSelection($0) }
            store.applySelectionSet(SelectionSets.Set(name: repo, keys: keys))
            PaletteCenter.shared.ask("confirmSelected")
        case .platformTab(let id):
            UserDefaults.standard.set(false, forKey: "showAll")
            UserDefaults.standard.set(id, forKey: "lastPlatform")
        case .selectionSet(let name):
            guard !store.observer, let set = SelectionSets.load().first(where: { $0.name == name }) else { return }
            let r = store.applySelectionSet(set)
            store.show(Store.Toast(text: r.skipped == 0 ? L("\(r.ticked) ticked: \(set.name).", "\(r.ticked) angehakt: \(set.name).")
                                   : L("\(r.ticked) ticked, \(r.skipped) skipped (gone, hidden or running): \(set.name).",
                                       "\(r.ticked) angehakt, \(r.skipped) übersprungen (weg, ausgeblendet oder laufend): \(set.name)."), ok: r.ticked > 0))
        case .search(let q):
            PaletteCenter.shared.searchRequest = (PaletteCenter.shared.searchRequest.n + 1, q)
        case .project(let v, let item):
            // The row as it is now, not as it was when the palette listed it.
            let i = store.items[item.platform]?.first { $0.id == item.id } ?? item
            switch v {
            case .deploy:
                guard i.deployable && !i.state.isActive && !store.observer else { refuse(i); return }
                if i.hasNewCommits || i.headSha == nil { if confirmSingle { deployItem = i } else { store.arm(i, .palette); store.pendingDeploy = i } }
                else { unchangedItem = i }
            case .rollback:
                guard i.deployable && !i.state.isActive && !store.observer else { refuse(i); return }
                rollbackItem = i
            case .log: logLine = nil; sheet = .log(i)
            case .open: if let l = i.link, let u = URL(string: l) { SafeLink.open(u) }
            case .dashboard:
                if let u = i.dashboardURL { SafeLink.open(u) }
                else {
                    // Vercel's address needs the team's slug; the script knows it and opens the page.
                    Task {
                        do { _ = try await Tool.run(["open", i.id, "--dashboard"], timeout: 30) }
                        catch { store.show(Store.Toast(text: Tool.shorten(error.localizedDescription), ok: false)) }
                    }
                }
            case .notes: noteText = store.note(i) ?? ""; noteItem = i
            case .preview:
                guard i.deployable && !i.state.isActive && !store.observer else { refuse(i); return }
                previewItem = i
            case .pin: store.togglePin(i)
            case .hide:
                if i.selected { store.toggle(i.platform, i.id) }
                store.hideWithUndo(i)
            case .show: store.unhide(Store.key(i))
            case .stop:
                guard i.state.isActive, !store.observer else {
                    store.show(Store.Toast(text: store.observer ? L("Observer mode: nothing is stopped from here.", "Beobachter-Modus: von hier wird nichts abgebrochen.")
                                           : L("\(Demo.mask(i.name)) is not running.", "\(Demo.mask(i.name)) läuft nicht."), ok: false))
                    return
                }
                stopItem = i
            case .fix:
                guard store.canFixWithClaude(i), !store.autofixBusy(i), !store.observer else {
                    store.show(Store.Toast(text: L("Claude cannot fix \(Demo.mask(i.name)) from here right now.", "Claude kann \(Demo.mask(i.name)) von hier gerade nicht beheben."), ok: false))
                    return
                }
                Task { await store.fixWithClaude(i) }
            case .checkSite: Task { await store.checkSiteNow(i) }
            case .summary: Pasteboard.copy(DeployConfirm.line(i, platform: true))
            case .repo: if let repo = i.repo, !Demo.on, let u = URL(string: GitHost.web(repo)) { SafeLink.open(u) }
            case .compare: if let u = i.compareURL, !Demo.on { SafeLink.open(u) }
            case .window: if i.repo != nil { openWindow(id: "project", value: Store.key(i)) }
            }
        }
    }
}

/// The palette's questions: the same words as the window's, so a deploy or rollback from here is
/// asked exactly like one from a row. A deploy goes through the window (deploy window, "only when
/// green", see `Store.pendingDeploy`) and then takes the usual wait before it starts.
private struct PaletteQuestions: ViewModifier {
    @ObservedObject var store: Store
    /// The window's checkbox in the deploy confirmation, remembered.
    @Binding var deployItem: Item?
    @Binding var unchangedItem: Item?
    @Binding var rollbackItem: Item?
    @Binding var noteItem: Item?
    @Binding var noteText: String
    /// Deploy was clicked: handed to the window once the question is gone.
    @State private var confirmed: Item?
    @State private var rollbackLine = ""
    @State private var lastGreen: Store.Job?

    private func shown(_ i: Item?) -> String { Demo.mask(i?.name ?? "") }
    private func binding(_ b: Binding<Item?>) -> Binding<Bool> { Binding(get: { b.wrappedValue != nil }, set: { if !$0 { b.wrappedValue = nil } }) }

    func body(content: Content) -> some View {
        content
            // The window's own question, checkbox included; the window deploys once the sheet is gone.
            .sheet(item: $deployItem, onDismiss: {
                if let i = confirmed { confirmed = nil; store.arm(i, .palette); store.pendingDeploy = i }
                else if let g = lastGreen { lastGreen = nil; store.deployOne(g.item, preview: false, sha: g.sha) }
            }) { i in DeployConfirmSheet(items: [i], platforms: false, costNote: store.costNote(for:), marks: store.confirmMarks, onDeploy: { confirmed = i }, atHead: true, onLater: { store.deployLater($0) },
                                         onLastGreen: { lastGreen = Store.Job(item: $0, sha: $1) }, critical: { store.isCritical($0) }) }
            .alert(L("Nothing new to deploy", "Nichts Neues zu deployen"), isPresented: binding($unchangedItem)) {
                Button(L("Cancel", "Abbrechen"), role: .cancel) { unchangedItem = nil }
                Button(L("Build anyway", "Trotzdem bauen")) { if let i = unchangedItem { store.arm(i, .palette); store.pendingDeploy = i }; unchangedItem = nil }
            } message: {
                Text(L("\(shown(unchangedItem)) is already on the newest commit. A build costs build minutes and changes nothing.",
                       "\(shown(unchangedItem)) ist schon auf dem neuesten Stand. Ein Build kostet Build-Minuten und ändert nichts."))
            }
            .alert(L("Roll back production?", "Live zurückrollen?"), isPresented: binding($rollbackItem)) {
                Button(L("Cancel", "Abbrechen"), role: .cancel) { rollbackItem = nil }
                Button(L("Roll back", "Zurückrollen"), role: .destructive) { if let i = rollbackItem, !store.observer { store.rollback(i) }; rollbackItem = nil }
            } message: {
                Text(Pins.rollbackMessage(L("\(shown(rollbackItem)) goes back to the deploy that was live before this one.",
                                            "\(shown(rollbackItem)) geht zurück auf den Stand, der davor live war."), item: rollbackItem)
                    + (rollbackLine.isEmpty ? "" : "\n\n" + rollbackLine))
            }
            .task(id: rollbackItem?.name) {
                rollbackLine = ""
                if let i = rollbackItem { rollbackLine = await RollbackPreview.load(i) ?? "" }
            }
            .alert(L("Note", "Notiz"), isPresented: binding($noteItem)) {
                TextField(L("e.g. only after the release mail", "z. B. erst nach der Release-Mail"), text: $noteText)
                Button(L("Cancel", "Abbrechen"), role: .cancel) { noteItem = nil }
                Button(L("Save", "Speichern")) { if let i = noteItem { store.setNote(i, noteText) }; noteItem = nil }
            } message: {
                Text(L("Shown under \(shown(noteItem)). Kept on this Mac only. A word with @ in front (like @pay) is a shortcut: type it in the palette, then a command.",
                       "Steht unter \(shown(noteItem)). Bleibt nur auf diesem Mac. Ein Wort mit @ davor (etwa @pay) ist ein Kürzel: in der Palette eingeben, dann ein Befehl."))
            }
    }
}

/// Shortcuts a person writes into a project's note: `@pay` finds that project's commands by "pay deploy".
enum PaletteAlias {
    static func aliases(_ note: String?) -> [String] {
        (note ?? "").split(whereSeparator: { $0.isWhitespace }).compactMap { w in
            guard w.hasPrefix("@"), w.count > 1 else { return nil }
            return String(w.dropFirst()).trimmingCharacters(in: .punctuationCharacters)
        }.filter { !$0.isEmpty }
    }
    /// Extra search texts, the shortcut first, so "pay dep" ranks the project's deploy command.
    static func texts(note: String?, _ en: String, _ de: String) -> [String] {
        aliases(note).flatMap { ["\($0) \(en)", "\($0) \(de)"] }
    }
}

// MARK: - Global hot keys (Settings → General, off by default)

/// A key that works from any app. A Carbon hot key: it needs no accessibility permission and sees only this one key
/// combination. ⌥⌘K (or another choice) opens the palette; a second one opens the next waiting session.
@MainActor
final class GlobalHotKey {
    typealias Choice = (label: String, key: Int, mods: Int)
    let id: UInt32
    let defaultsKey: String
    let choiceKey: String
    /// The keys to choose from (FEA-123); the first is the default.
    let choices: [Choice]
    private var ref: EventHotKeyRef?
    private var registered: Int?
    /// The last attempt to take the key failed (another app holds it, say).
    private(set) var failed = false
    private static var handler: EventHandlerRef?

    private init(id: UInt32, defaultsKey: String, choiceKey: String, choices: [Choice]) {
        self.id = id; self.defaultsKey = defaultsKey; self.choiceKey = choiceKey; self.choices = choices
    }

    static let palette = GlobalHotKey(id: 1, defaultsKey: "paletteHotKey", choiceKey: "paletteHotKeyChoice", choices: [
        ("⌥⌘K", kVK_ANSI_K, cmdKey | optionKey),
        ("⌃⌥⌘K", kVK_ANSI_K, cmdKey | optionKey | controlKey),
        ("⌃⌥⌘D", kVK_ANSI_D, cmdKey | optionKey | controlKey),   // ⌥⌘D alone is the system's "Hide Dock"
        ("⌃⌥Space", kVK_Space, controlKey | optionKey),
    ])
    static let nextWaiting = GlobalHotKey(id: 2, defaultsKey: "nextWaitingShortcut", choiceKey: "nextWaitingShortcutChoice", choices: [
        ("⌃⌥⌘J", kVK_ANSI_J, cmdKey | optionKey | controlKey),
        ("⌃⌥⌘N", kVK_ANSI_N, cmdKey | optionKey | controlKey),
        ("⌃⌥⌘W", kVK_ANSI_W, cmdKey | optionKey | controlKey),
        ("⌥⌘J", kVK_ANSI_J, cmdKey | optionKey),   // not the default: browsers open their console with it
    ])

    var choice: Int { let c = UserDefaults.standard.integer(forKey: choiceKey); return choices.indices.contains(c) ? c : 0 }
    var label: String { choices[choice].label }

    /// Takes or frees the key as the setting says. False when it is wanted but could not be taken.
    @discardableResult func update() -> Bool {
        let on = UserDefaults.standard.bool(forKey: defaultsKey)
        // Another key chosen: the old one goes first.
        if let r = ref, !on || registered != choice { UnregisterEventHotKey(r); ref = nil; registered = nil }
        if on && ref == nil { failed = !register() } else if !on { failed = false }
        return !failed
    }

    /// One handler for every key: it reads which one was pressed.
    private static func install() -> Bool {
        if handler != nil { return true }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let id = pressed.id
            Task { @MainActor in
                if id == GlobalHotKey.nextWaiting.id { SessionControlStore.shared.showNextWaiting() } else { PaletteCenter.shared.summon() }
            }
            return noErr
        }, 1, &spec, nil, &handler)
        if status != noErr { Log.write("hot key: handler \(status)") }
        return status == noErr
    }

    private func register() -> Bool {
        guard Self.install() else { return false }
        var r: EventHotKeyRef?
        let hotKey = EventHotKeyID(signature: OSType(0x4443_4B50), id: id)   // "DCKP"
        let c = choices[choice]
        let status = RegisterEventHotKey(UInt32(c.key), UInt32(c.mods), hotKey, GetApplicationEventTarget(), 0, &r)
        if status == noErr { ref = r; registered = choice; return true }
        Log.write("hot key \(id): register \(status)")
        return false
    }
}

/// The switch and the key of one global hot key.
private struct HotKeyRows: View {
    let hotKey: GlobalHotKey
    let title: String
    @AppStorage private var on: Bool
    @AppStorage private var choice: Int
    @State private var taken: Bool

    init(_ hotKey: GlobalHotKey, title: String) {
        self.hotKey = hotKey; self.title = title
        _on = AppStorage(wrappedValue: false, hotKey.defaultsKey)
        _choice = AppStorage(wrappedValue: 0, hotKey.choiceKey)
        _taken = State(initialValue: hotKey.failed)
    }

    var body: some View {
        Toggle(title, isOn: $on)
            .onChange(of: on) { _, v in
                // Taken by another app: the switch goes back and says why, instead of staying "on".
                if !hotKey.update() && v { on = false; taken = true } else if v { taken = false }
            }
        Picker(L("Key", "Taste"), selection: $choice) {
            ForEach(hotKey.choices.indices, id: \.self) { Text(hotKey.choices[$0].label).tag($0) }
        }
        .disabled(!on)
        .onChange(of: choice) { _, _ in
            if on, !hotKey.update() { on = false; taken = true } else { taken = false }
        }
        if taken {
            ErrorText(L("\(hotKey.label) is already used by another app.", "\(hotKey.label) wird schon von einer anderen App benutzt."))
        }
    }
}

/// The section in Settings.
struct CommandPaletteSettings: View {
    var body: some View {
        Section(L("Command palette", "Befehlspalette")) {
            HotKeyRows(.palette, title: L("A key opens the command palette from any app", "Eine Taste öffnet die Befehlspalette aus jeder App"))
            Text(L("In the window, ⌘K always opens it. Deploys and rollbacks from the palette still ask first.",
                   "Im Fenster öffnet ⌘K sie immer. Deploys und Rollbacks aus der Palette fragen trotzdem vorher."))
                .font(.caption).foregroundStyle(.secondary)
        }
        Section(L("Waiting sessions", "Wartende Sitzungen")) {
            HotKeyRows(.nextWaiting, title: L("A key opens the next waiting session from any app", "Eine Taste öffnet die nächste wartende Sitzung aus jeder App"))
            Text(L("Brings the Claude Code sessions window forward with the message field of the session that has waited longest. Nothing is sent without your click.",
                   "Holt das Fenster der Claude-Code-Sitzungen nach vorne, mit dem Nachrichtenfeld der Sitzung, die am längsten wartet. Ohne deinen Klick wird nichts gesendet."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
