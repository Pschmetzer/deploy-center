// Deploy Center — The main window: list, banners, footer and its questions.
// The costs sheet, the setup screens and one row are in CostsSheet.swift, SetupViews.swift and Row.swift.

import SwiftUI
import AppKit
import Charts
import UserNotifications
import ServiceManagement

// MARK: - Window

extension Color {
    /// Orange for small warning text: darker in light mode, so 10-pt text stays readable (≈ 4.5:1).
    static let warningText = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            ? .systemOrange : NSColor(red: 0.70, green: 0.33, blue: 0.0, alpha: 1)
    })
    /// Red and blue for small text: darker in light mode (≥ 4.5:1 on white), the system colours in dark mode.
    static let dangerText = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            ? .systemRed : NSColor(red: 0.78, green: 0.10, blue: 0.10, alpha: 1)
    })
    static let infoText = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            ? .systemBlue : NSColor(red: 0.0, green: 0.36, blue: 0.80, alpha: 1)
    })
    /// "Live", "merged", a clean deploy: green, or blue in Settings → General → "Colour-blind
    /// friendly" (FEA-128), so it never hangs on telling red from green. Red stays red; the
    /// symbols (checkmark, octagon) differ as well.
    static var good: Color { UserDefaults.standard.bool(forKey: colorBlindKey) ? Color(red: 0.0, green: 0.45, blue: 0.70) : Color(nsColor: goodGreen) }
    /// Green words (signed in, done, +lines): `good` for text. Colour-blind friendly, the readable blue of `infoText`
    /// (`good`'s own blue is too dim for small text in dark mode). `good` stays for symbols and fills.
    static var successText: Color { UserDefaults.standard.bool(forKey: colorBlindKey) ? infoText : Color(nsColor: goodGreen) }
    /// Darker than the system green in light mode, which is hard to read there as text (≥ 4.5:1 on white).
    static let goodGreen = NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            ? .systemGreen : NSColor(srgbRed: 0.10, green: 0.50, blue: 0.20, alpha: 1)
    }
    static let colorBlindKey = "colorBlind"
}

struct ContentView: View {
    /// The least width of the window's own half: its content asks for it and the split beside the docked browser promises
    /// the same. A smaller promise lets the split squeeze the half and cut its content off on both sides.
    static let chromeMinWidth: CGFloat = 680
    @ObservedObject var store: Store
    @ObservedObject private var browser = AppBrowser.shared   // docked as the right half (AppBrowser.swift)
    @ObservedObject private var sessionsMon = DesktopSessionsMonitor.shared   // the finished-sessions capsule keeps the bar
    @AppStorage(LocalSessionsMonitor.key) private var sessionsOn = true
    @Environment(\.openWindow) var openWindow
    // The tab and the filter are remembered between launches. The tab is a provider id ("vercel");
    // older versions kept "Vercel", which reads the same lowercased.
    @AppStorage("lastPlatform") private var platformRaw = "vercel"
    // Read by Color.good; here so the list draws again when it is switched.
    @AppStorage(Color.colorBlindKey) private var colorBlind = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// Floating notes: frosted glass, or plain when "Reduce transparency" is on.
    private var panelFill: AnyShapeStyle { reduceTransparency ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial) }
    @State private var showAllTriggers = false
    @State private var search = ""
    /// What the list filters by: `search` after a short pause, so typing does not re-filter every key.
    @State private var appliedSearch = ""
    @State private var searchDebounce: Task<Void, Never>?
    @State var confirming = false
    @State private var confirmingOff = false
    /// The deploy window's rule while it is closed, the platforms waiting for "Deploy anyway…", and why.
    @State private var freezeReason: String?
    /// What "Deploy anyway" starts, with the reason, once the deploy window was found closed.
    @State private var frozenRun: ((String) -> Void)?
    /// A deploy run is being started (owner check, deploy window check): a second ⌘↩ meanwhile does nothing.
    @State private var startingDeploy = false
    @State private var askingWhy = false
    @State private var forceText = ""
    /// The platform whose auto-deploy banner was clicked (on "All" both can have one).
    @State private var offPlatform = Platform.vercel
    @AppStorage("onlyChanged") private var savedOnlyChanged = false
    /// Set by the palette, the menu bar or the summary for this session only: the remembered
    /// filter and tab stay what the person chose (a click on the filter or a tab takes over again).
    @State private var onlyChangedNow: Bool?
    @State private var showAllNow: Bool?
    @AppStorage(TabFilter.key) private var onlyChangedTabs = ""
    private var filterTab: String { showsAll ? "all" : currentId }
    private var onlyChanged: Bool {
        get { onlyChangedNow ?? TabFilter.value(onlyChangedTabs, tab: filterTab, fallback: savedOnlyChanged) }
        nonmutating set { onlyChangedTabs = TabFilter.setting(onlyChangedTabs, tab: filterTab, on: newValue); onlyChangedNow = nil }
    }
    private var showAll: Bool {
        get { showAllNow ?? savedShowAll }
        nonmutating set { savedShowAll = newValue; showAllNow = nil }
    }
    @State var rollbackItem: Item?
    @State private var rollbackLine = ""
    @FocusState private var searchFocused: Bool
    @State var unchangedItem: Item?
    @State var detailItem: Item?
    @AppStorage("showAll") private var savedShowAll = false
    @State private var showCosts = false
    @State var linkRepoItem: Item?
    @State var linkRepoText = ""
    @State var linkRepoError: String?
    @State private var showShortcuts = false
    @State private var showPreviews = false
    @State var pathItem: Item?
    @State var budgetItem: Item?
    @State var budgetText = ""
    @State private var showMessages = false
    @State private var showJournal = false
    /// The kind the history opens on (the card after a break); nil: all.
    @State private var journalKind: JournalEntry.Kind?
    @State private var showFirstStart = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(FirstStart.key) private var firstStartDone = false
    @State var pathText = ""
    @State var siteText = ""
    /// The address asked before this project goes live (`Preflight`), in the same question.
    @State var preflightText = ""
    @State var noteItem: Item?
    @State private var noteUntil: Date?
    @State var noteText = ""
    @State var logItem: Item?
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorSchemeContrast) private var contrast
    /// A single deploy from the row menu, asked first like from the palette.
    @State var askDeployItem: Item?
    /// Deploy was clicked in the question: started once its sheet is gone.
    @State private var confirmedItem: Item?
    @State private var lastGreen: Store.Job?
    /// "Try again" of a failed run that had options (a commit, a cleared cache): kept over the question.
    @State var retryJob: Store.Job?
    @State private var confirmedAll = false
    /// The rows that were ticked when "Deploy" was clicked in the confirmation: exactly these go out.
    @State private var confirmedKeys: Set<String> = []
    @AppStorage("confirmSingleDeploy") var confirmSingle = true
    @State private var confirmingStop = false
    @State private var showPlanned = false
    @AppStorage("mainHideAIButton") private var hideAIButton = false
    /// The project a menu-bar click or a link asked for: the list shows exactly that one (by its
    /// `Store.key`, so "app" on Vercel is not shown with "app" on Render), or every one of that name.
    @State private var exactName: String?
    @State private var exactKey: String?
    /// Load errors shown in full (the banner shows two lines first).
    @State private var expandedErrors: Set<Platform> = []
    /// Triggers the person chose to ignore (kept), provider problems closed until they change,
    /// and an update skipped until the next version.
    @AppStorage("ignoredTriggers") private var ignoredTriggers = ""
    /// Kept across launches; the same problems in another order are still the closed ones.
    @AppStorage("closedProviderIssues") private var closedIssuesRaw = ""
    static func issuesKey(_ issues: [String]) -> String { Set(issues).sorted().joined(separator: "\n") }
    private var providerIssuesClosed: Bool { !closedIssuesRaw.isEmpty && Self.issuesKey(store.providerIssues) == closedIssuesRaw }
    private var activeTriggers: [Trigger] {
        let ignored = Set(ignoredTriggers.split(separator: "\n").map(String.init))
        return store.triggers.filter { !ignored.contains($0.id) && $0.kind != "retry" }
    }
    private var triggerRetry: Trigger? { store.triggers.first { $0.kind == "retry" } }   // nearly every read failed: grey, no alarm
    /// A failed deploy's line stays until it is closed; the store clears every line after 5 s.
    @State private var stickyError: Store.Toast?
    /// Banner ground: stronger with "Increase contrast".
    private func ground(_ c: Color, _ o: Double) -> Color { c.opacity(contrast == .increased ? min(1, o * 2.5) : o) }

    /// Read so the window redraws at once when demo mode is switched.
    @AppStorage("demoMode") private var demoMode = false

    /// A project name as the screen may show it.
    private func shown(_ name: String?) -> String { Demo.mask(name ?? "") }
    private var allItems: [Item] { store.allItems }
    /// The project a message is about, while it is still in the list and has a build log.
    private func messageItem(_ m: Store.Message) -> Item? {
        guard let k = m.project, let i = allItems.first(where: { Store.key($0) == k }),
              store.provider(i.platform)?.caps.logs != false else { return nil }
        return i
    }

    // MARK: Tabs, from the enabled providers

    private var providers: [ProviderInfo] { store.enabledProviders }
    private var tabLayout: TabLayout { TabLayout.decide(providers.count) }
    private var tabs: [ProviderTab] { ProviderTab.tabs(providers) }
    /// The tab on screen: the remembered one while it exists, else the first provider.
    private var currentTab: ProviderTab {
        ProviderTab.resolve(showAll ? .all : .provider(platformRaw.lowercased()), in: tabs)
    }
    private func select(_ t: ProviderTab) {
        switch t {
        case .all: showAll = true
        case .provider(let id):
            showAll = false; platformRaw = id
            // "host:render" on the Vercel tab would leave the list empty.
            if let p = SearchQuery(search).platform, p != id { search = ActiveFilters.removing("platform", from: search) }
        }
    }
    private var tabBinding: Binding<ProviderTab> { Binding(get: { currentTab }, set: { select($0) }) }
    /// "All" is on screen (never with a single provider: it has no tabs).
    private var showsAll: Bool { currentTab == .all }
    /// The provider of the tab, or under "All" the one chosen last: its setup screen and errors show.
    private var currentId: String {
        if case .provider(let id) = currentTab { return id }
        let last = platformRaw.lowercased()
        return providers.contains { $0.id == last } ? last : (providers.first?.id ?? "vercel")
    }
    /// The app's loader for that provider; nil for one the app cannot list yet.
    var platform: Platform? { Platform.allCases.first { $0.cli == currentId } }
    private var currentLabel: String { providers.first { $0.id == currentId }?.label ?? currentId }

    /// Projects with changes on a platform, without the hidden ones: the list leaves them out too.
    static func changedShown(_ store: Store, _ p: Platform) -> Int { store.changedCount(p) }

    /// Under a repo header: "3 projects · 12 commits waiting". The commits are the branch's, so the
    /// largest count of one project, not the sum (they share the commits).
    static func repoSummary(_ items: [Item]) -> String {
        let n = items.count
        // Each branch once: production and staging wait for different commits.
        var perBranch: [String: Int] = [:]
        for i in items where i.hasNewCommits { perBranch[RepoGroup.branch(i.ref)] = max(perBranch[RepoGroup.branch(i.ref)] ?? 0, i.pendingCommits ?? 0) }
        let waiting = perBranch.values.reduce(0, +)
        let projects = L("\(n) \(n == 1 ? "project" : "projects")", "\(n) \(n == 1 ? "Projekt" : "Projekte")")
        let failed = items.filter { Row.keyFigure($0) == .failed }.count
        let failedText = failed > 0 ? " · " + L("\(failed) failed", "\(failed) fehlgeschlagen") : ""
        guard waiting > 0 else { return projects + failedText + " · " + L("nothing waiting", "nichts wartet") }
        return projects + failedText + " · " + L("\(waiting) \(waiting == 1 ? "commit waits" : "commits waiting")",
                                    "\(waiting) \(waiting == 1 ? "Commit wartet" : "Commits warten")")
    }


    /// The tab's badge: only what waits (the totals are in the tooltip).
    private static func tabCount(_ store: Store, _ p: Platform) -> String {
        tabCountText(shown: (store.items[p] ?? []).filter { !store.isHidden($0) }.count, waiting: changedShown(store, p))
    }

    /// Only shown projects count, so both numbers measure the same rows.
    static func tabCountText(shown: Int, waiting: Int) -> String {
        waiting > 0 ? "\(waiting)" : ""
    }

    /// "All", or the provider's name.
    private func tabName(_ t: ProviderTab) -> String {
        guard case .provider(let id) = t else { return L("All", "Alle") }
        return providers.first { $0.id == id }?.label ?? id
    }

    /// The name with its counts, for the header.
    private func tabTitle(_ t: ProviderTab) -> String {
        if t == .all {
            let all = providers.compactMap(\.platform)
            let shown = all.flatMap { store.items[$0] ?? [] }.filter { !store.isHidden($0) }.count
            return tabName(t) + "  " + Self.tabCountText(shown: shown, waiting: all.map { store.changedCount($0) }.reduce(0, +))
        }
        guard case .provider(let id) = t, let p = Platform.allCases.first(where: { $0.cli == id }) else { return tabName(t) }
        return tabName(t) + "  " + Connection.tabCount(p, store.doctor, count: Self.tabCount(store, p))
    }

    private func tabSpoken(_ t: ProviderTab) -> String {
        guard case .provider(let id) = t, let p = Platform.allCases.first(where: { $0.cli == id }) else { return tabTitle(t) }
        return Connection.tabSpoken(p, store.doctor, connected: Self.tabLabel(store, p))
    }

    private var tabCommands: [WindowActions.TabCommand] {
        let keys = ProviderTab.shortcuts(tabs)
        var out: [WindowActions.TabCommand] = []
        for t in tabs {
            if let d = keys[t] { out.append(WindowActions.TabCommand(title: tabName(t), digit: d, run: { select(t) })) }
        }
        return out
    }

    /// The window title's second line walks all rows, so it is kept in state and rebuilt a moment after the store
    /// changed (see the `onReceive` below), not on every run of the body.
    @State private var subtitleCache = ""
    @State private var subtitleTask: Task<Void, Never>?

    private var waitingSubtitle: String {
        // The list's own scope (the tab, or every platform under "All"): the same count as the summary bar and the
        // "Waiting" chip (Store.isWaiting), in the same words.
        let n = store.waiting(for: scopes).projects
        let failed = store.failedCount(scopes)
        let waits = n == 0 ? "" : waitingProjectsText(n)
        let bad = failed == 0 ? "" : L("\(failed) with a failed build", "\(failed) mit fehlgeschlagenem Build")
        let did = HeaderRules.todayText(JournalStats.todaySummary(SearchJournal.recent()))
        return [waits, bad, did].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func tabLabel(_ store: Store, _ p: Platform) -> String {
        let n = (store.items[p] ?? []).filter { !store.isHidden($0) }.count, c = Self.changedShown(store, p)
        return L("\(p.rawValue), \(plural(n, "project", "projects")), \(c) with changes", "\(p.rawValue), \(plural(n, "Projekt", "Projekte")), \(c) mit Änderungen")
    }

    /// The platforms the list shows: the tab's, or every enabled one under "All".
    private var scopes: [Platform] { showsAll ? providers.compactMap(\.platform) : (platform.map { [$0] } ?? []) }

    /// What the search can choose from: the tab's rows, without hidden ones, under "Changed only" if on.
    private var listable: [Item] {
        Self.listed(scopes.flatMap { store.items[$0] ?? [] }, onlyChanged: onlyChanged, hidden: { store.isHidden($0) })
    }

    /// The sorted list with the favourite repos lifted to the top (RepoFavorites.swift). Worked out on each call:
    /// for clicks and keys. A redraw takes `listRows` once and hands it on.
    private var visible: [Item] { RepoFavorites.lift(sorted(listable), favorites: favoriteRepos) }

    /// The rows of one redraw: header, list, footer and More menu read the same ones, so the list is filtered and
    /// sorted once per redraw, not once for each of them.
    private struct ListRows { let listable: [Item]; let visible: [Item]; let shown: [Item] }
    private var listRows: ListRows {
        let listable = self.listable
        let visible = RepoFavorites.lift(sorted(listable), favorites: favoriteRepos)
        return ListRows(listable: listable, visible: visible, shown: HiddenTicks.unfolded(visible, collapsed: collapsedRepos))
    }

    private func sorted(_ listable: [Item]) -> [Item] {
        var all = listable
        if let key = exactKey {
            all = all.filter { Store.key($0) == key }
        } else if let exact = exactName {
            all = all.filter { $0.name == exact }
        } else if !appliedSearch.isEmpty {
            let q = SearchQuery(appliedSearch)
            let journal = q.pr == nil && !q.excluded.contains(where: { $0.pr != nil }) ? [] : SearchJournal.recent()
            all = all.filter { SearchFilter.matches($0, q, note: store.note($0), marks: store.searchMarks($0, journal)) }
        }
        // Pinned first, then what waits to go live (most commits first), then the rest by name.
        let pins = PinOrder.sorted(all.filter { store.isPinned($0) }, order: PinOrder.parse(pinOrder), key: Store.key)
        let rest = all.filter { !store.isPinned($0) }
        let byName: (Item, Item) -> Bool = { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        switch sortOrder {
        case "name": return pins + rest.sorted(by: byName)
        case "oldest":
            // The longest wait first; rows with nothing waiting after them, by name.
            let since: (Item) -> Date = { $0.hasNewCommits ? ($0.oldestPendingAt ?? .distantFuture) : .distantFuture }
            return pins + rest.sorted { a, b in since(a) != since(b) ? since(a) < since(b) : byName(a, b) }
        case "risk":
            // What is riskiest to take live first (RiskRank); the rest by name.
            let r: (Item) -> Int = { RiskRank.score($0) }
            return pins + rest.sorted { a, b in r(a) != r(b) ? r(a) > r(b) : byName(a, b) }
        case "recent":
            return pins + rest.sorted { a, b in
                if a.lastAt != b.lastAt { return (a.lastAt ?? .distantPast) > (b.lastAt ?? .distantPast) }
                return byName(a, b)
            }
        case "cost":
            let cost = Dictionary((store.costs?.projects ?? []).map { ($0.name, $0.build) }, uniquingKeysWith: { a, _ in a })
            let c: (Item) -> Double = { $0.platform == .vercel ? (cost[$0.name] ?? 0) : 0 }
            return pins + rest.sorted { a, b in c(a) != c(b) ? c(a) > c(b) : byName(a, b) }
        default: break
        }
        let changed = rest.filter { $0.hasNewCommits && $0.deployable }
            .sorted {
                let a = $0.pendingCommits ?? 0, b = $1.pendingCommits ?? 0
                if a != b { return a > b }
                if ($0.repo ?? "") != ($1.repo ?? "") { return ($0.repo ?? "") < ($1.repo ?? "") }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        let others = rest.filter { !($0.hasNewCommits && $0.deployable) }
        // Projects of one repo stay together, so they can sit under one repo header.
        let usual = store.fixPRLifted(pins + changed + others.sorted(by: byName), after: pins.count, on: sortOrder == "waiting")
        guard sortOrder == "failed" else {
            return RepoGroup.cluster(sortOrder != "waiting" || !appliedSearch.isEmpty ? usual
                                     : ParkedRows.arranged(usual, show: showParked, pinned: { store.isPinned($0) }))
        }
        // Failed last deploys first, otherwise as usual; a repo goes where its first row is.
        let failed = usual.filter { Row.keyFigure($0) == .failed }
        return RepoGroup.cluster(failed + usual.filter { Row.keyFigure($0) != .failed })
    }

    /// How the list is sorted, remembered. "waiting" is the usual order.
    @AppStorage("sortOrder") private var sortOrder = "waiting"
    @AppStorage(PinOrder.key) private var pinOrder = ""
    @AppStorage("showParked") private var showParked = false

    @ViewBuilder private var sortChoices: some View {
        Text(L("Waiting first", "Wartende zuerst")).tag("waiting")
        Text(L("Waiting longest first", "Am längsten wartende zuerst")).tag("oldest")
        Text(L("Failed first", "Fehler zuerst")).tag("failed")
        Text(L("Risk first", "Risiko zuerst")).tag("risk")
        Text(L("Last deployed", "Zuletzt deployt")).tag("recent")
        Text(L("Build costs (Vercel)", "Build-Kosten (Vercel)")).tag("cost")
        Text(L("Name", "Name")).tag("name")
    }

    private var sortMenu: some View {
        Picker(selection: $sortOrder) {
            sortChoices
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .pickerStyle(.menu).fixedSize()
        .help(L("Sort the list (pinned stay on top)", "Liste sortieren (Angeheftete bleiben oben)"))
        .accessibilityLabel(L("Sort", "Sortieren"))
    }

    private var changedToggle: some View {
        Toggle(isOn: Binding(get: { onlyChanged }, set: { onlyChanged = $0 })) {
            // On or off is seen by the symbol, not only by the button's ground.
            Label(HeaderFold.changedOnlyTitle, systemImage: onlyChanged ? "checkmark.circle.fill" : "circle")
                .labelStyle(.titleAndIcon)
        }
        .toggleStyle(.button)
        .fixedSize()
        .help(L("Only projects with a merged commit that is not live yet",
                "Nur Projekte mit einem gemergten Commit, der noch nicht live ist"))
    }

    /// The header's tools as one menu, for a narrow window.
    private var foldedTools: some View {
        Menu {
            Toggle(HeaderFold.changedOnlyTitle, isOn: Binding(get: { onlyChanged }, set: { onlyChanged = $0 }))
            Picker(L("Sort", "Sortieren"), selection: $sortOrder) { sortChoices }
            Menu(L("Saved searches", "Gespeicherte Suchen")) { savedSearchItems }
        } label: {
            Image(systemName: onlyChanged ? "ellipsis.circle.fill" : "ellipsis.circle")
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help(HeaderFold.moreHelp(onlyChanged: onlyChanged))
        .accessibilityLabel(L("Filter and sort", "Filter und Sortierung"))
        .accessibilityValue(onlyChanged ? L("changed only is on", "nur mit Änderungen ist an") : "")
    }

    /// The note dialog's text; a note that looks like a token says so, as notes are kept in plain text.
    private var noteMessage: String {
        let base: String = L("Shown under \(shown(noteItem?.name)). Kept on this Mac only.", "Steht unter \(shown(noteItem?.name)). Bleibt nur auf diesem Mac.")
        guard LogTools.maskSecrets(noteText) != noteText else { return base }
        return base + " " + L("This may hold a secret or personal data: notes are stored as plain text.",
                              "Das enthält vielleicht ein Geheimnis oder persönliche Daten: Notizen liegen als Klartext.")
    }
    private func noteSheet(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Note", "Notiz")).font(.headline)
            Text(noteMessage).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $noteText)
                .font(.body).frame(height: 110)
                .border(Color.secondary.opacity(0.3))
                .accessibilityLabel(L("Note, e.g. only after the release mail", "Notiz, z. B. erst nach der Release-Mail"))
            NoteUntilPicker(until: $noteUntil).onAppear { noteUntil = NoteExpiry.lastDay(Store.key(item)) }
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen")) { noteItem = nil }.keyboardShortcut(.cancelAction)
                // ⌘↩: Return alone starts a new line.
                Button(L("Save", "Speichern")) { store.setNote(item, noteText); NoteExpiry.set(Store.key(item), noteUntil); noteItem = nil }
                    .keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
            }
        }
        .padding(20).frame(width: 420)
    }
    private var selectedAll: [Item] { scopes.flatMap { store.selected($0) } }

    /// A tick; with Shift held, everything between the last tick and this one (as the list shows it).
    @State private var lastTicked: String?
    func tick(_ item: Item) {
        let key = Store.key(item)
        let visible = shownRows
        if NSEvent.modifierFlags.contains(.shift), let last = lastTicked,
           let a = visible.firstIndex(where: { Store.key($0) == last }), let b = visible.firstIndex(where: { Store.key($0) == key }) {
            // Like a mail list: the whole range takes the state the clicked row gets.
            let on = !item.selected
            for i in visible[min(a, b)...max(a, b)] where i.releasable && !i.state.isActive && i.selected != on {
                store.toggle(i.platform, i.id)
            }
        } else {
            // "Same changes as above": the rows that share this row's waiting commits are ticked and unticked with it,
            // in the order of the list (IDEEN-NACHTRAG 19).
            let on = !item.selected
            store.toggle(item.platform, item.id)
            for o in HeaderRules.sharing(item, in: visible) where o.selected != on { store.toggle(o.platform, o.id) }
        }
        // The keyboard highlight follows the click, so ⌘L and the ⌥⌘ keys act on the row just touched.
        cursor = key
        lastTicked = key
    }

    /// The rows on screen: `visible` without the folded repos.
    private var shownRows: [Item] { HiddenTicks.unfolded(visible, collapsed: collapsedRepos) }

    /// Unfolds the repos that hold a ticked row.
    private func expandTicked() {
        let repos = RepoGroup.groups(listable).filter { $0.items.contains(where: \.selected) }.compactMap(\.repo)
        collapsedReposRaw = collapsedRepos.subtracting(repos).sorted().joined(separator: "\n")
    }

    // Split in three: one long chain of modifiers is too much for the type checker of older Xcodes.
    var body: some View { dialogs.commandPalette(store: store) }

    private var chrome: some View {
        let rows = listRows
        return VStack(spacing: 0) {
            header(rows).toolbar { if compactHeader { ToolbarItem(placement: .principal) { tabPicker } } }
            operatorSuggestions
            Divider()
            SinceCardView(waiting: store.waiting.projects, history: { journalKind = $0; showJournal = true }, showWaiting: { showAllNow = true; onlyChangedNow = true })
            DoneTodayBar()   // Claude sessions finished today (DoneToday.swift)
            ControlRoom(store: store, changedProjects: store.waiting.projects, openLog: { if store.provider($0.platform)?.caps.logs != false { logItem = $0 } })   // ControlRoom.swift
            noticeArea; UpdateNoticeLine()   // a found update stays as a line (UpdateNoticeLine.swift)
            if let err = store.doctorError, !scopes.allSatisfy({ (store.items[$0] ?? []).isEmpty }) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    Text(L("The access check failed: ", "Die Zugangsprüfung ist fehlgeschlagen: ") + (Self.friendlyError(err, "Deploy Center") ?? Demo.scrub(err, items: allItems)))
                        .font(.callout).lineLimit(2).help(Demo.scrub(err, items: allItems))
                    Spacer()
                    Button(L("Try again", "Nochmal versuchen")) { Task { await store.start() } }
                }
                .modifier(BannerStyle(fill: ground(.orange, 0.1), spoken: L("Warning", "Warnung")))
            }
            // Side by side where the window is wide enough, else one under the other.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) { quickFilters.fixedSize(); summaryBar }
                VStack(spacing: 0) { summaryBar; quickFilters }
            }
            if !allItems.isEmpty {
                ActiveFilterChips(store: store, search: $search, onlyChanged: Binding(get: { onlyChanged }, set: { onlyChanged = $0 }),
                                  platformChip: chipPlatforms.count > 1)
                SavedSearchBar(search: $search)
            }
            if !nothingConnected { SavingsEntry(store: store) }
            content(rows)
                // Over the list, not above it: the list does not jump when the line comes and goes.
                .overlay(alignment: .top) {
                    if let msg = store.busyMessage {
                        HStack { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")); Text(msg).font(.callout) }
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(panelFill))
                            .padding(.top, 8)
                            .transition(.opacity)
                    }
                }
            PauseBanner(store: store)
            Divider()
            footer(rows)
        }
        .frame(minWidth: Self.chromeMinWidth, minHeight: 540)
        .overlay(alignment: .bottom) {
            if let t = store.toast ?? stickyError {
                HStack(spacing: 10) {
                    Label(Demo.scrub(t.text, items: allItems), systemImage: t.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    if let label = t.undoLabel, let undo = t.undo {
                        // ⌘Z too, but not while a text field has the keyboard: there it undoes typing.
                        let typing = searchFocused || SelectAllTarget.isText(NSApp.keyWindow?.firstResponder)
                        Button(typing ? label : label + " (⌘Z)") { undo(); store.toast = nil }.buttonStyle(.link)
                            .keyboardShortcut(typing ? nil : KeyboardShortcut("z"))
                    } else if !t.ok {
                        // A failure says where to look next, not only that it failed.
                        Button(L("Details", "Details")) {
                            if let i = t.project.flatMap({ store.item(key: $0) }), store.provider(i.platform)?.caps.logs != false { logItem = i }
                            else { showMessages = true }
                        }
                        .buttonStyle(.link)
                        .help(L("The build log of the project, else the messages with the reason", "Das Build-Log des Projekts, sonst die Meldungen mit dem Grund"))
                    }
                    Button { store.toast = nil; stickyError = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).help(L("Close", "Schließen")).accessibilityLabel(L("Close", "Schließen"))
                }
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(panelFill))
                    .overlay(Capsule().stroke(t.ok ? Color.good.opacity(0.5) : Color.red.opacity(0.5)))
                    // The pointer on it holds it, so a long message can be read to the end.
                    .onHover { store.holdToast($0) }
                    .padding(.bottom, 72)
                    // Esc closes it, like any passing message.
                    .background {
                        // Not when it holds an Undo or Cancel (the rollback countdown): a stray Esc, for example when
                        // leaving the search field, must not remove the last way to stop it. Those close by click.
                        if t.undo == nil {
                            Button("") { store.toast = nil; stickyError = nil }
                                .keyboardShortcut(.cancelAction)
                                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                        }
                    }
                    // With "Reduce motion" it only fades.
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            if let t = keyHintText, store.toast == nil {
                Text(t).font(.callout.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(panelFill)).overlay(Capsule().stroke(Color.secondary.opacity(0.4)))
                    // Above a failure that is still showing, not on top of it.
                    .padding(.bottom, stickyError == nil ? 72 : 130).transition(.opacity)
            }
        }
        .onChange(of: store.toast) { _, t in
            guard let t else { return }
            // Said out loud once, instead of a region that "updates frequently".
            AccessibilityNotification.Announcement(Demo.scrub(t.text, items: allItems) + (t.undo == nil ? "" : ". " + (t.undoLabel ?? "") + ": " + L("Command Z", "Befehl Z"))).post()
            // Only a newer failure replaces it. A countdown never stays: its "Cancel" would do nothing afterwards.
            if !t.ok, t.until == nil { stickyError = t }
            // A failure that stays until it is closed is a stale one after a while: it lets go after two minutes
            // (the messages list still has it).
            if !t.ok, !UserDefaults.standard.bool(forKey: "longToasts") {
                Task { try? await Task.sleep(nanoseconds: 120 * 1_000_000_000); if stickyError == t { stickyError = nil } }
            }
        }
        // Mission Control and the window title say what waits; the Dock badge is set by the app
        // delegate, so it stays current with the window closed.
        .navigationSubtitle(subtitleCache)
        .onAppear { subtitleCache = waitingSubtitle }
        // The wait lives in state, not in the subscription: a publisher rebuilt on every body run would lose it.
        .onReceive(store.objectWillChange) { _ in
            subtitleTask?.cancel()
            subtitleTask = Task {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                let t = waitingSubtitle
                if t != subtitleCache { subtitleCache = t }
            }
        }
        // Not while a sheet is open: there ⌘F belongs to the build log's find bar.
        .focusedSceneValue(\.windowActions, logItem != nil || detailItem != nil || showJournal || showCosts || showShortcuts || showPreviews ? nil
                           : WindowActions(tabs: tabCommands, search: { searchFocused = true },
                                           history: { showJournal = true },
                                           costs: store.costs == nil ? nil : { showCosts = true },
                                           messages: store.messages.isEmpty ? nil : { showMessages = true },
                                           codex: { store.openSettings(.claude, anchor: "codex") },
                                           selectChanged: waitsForFreshList ? nil : { selectAllCommand() },
                                           clearSelection: selectedAll.isEmpty ? nil : { store.clearTicks(scopes) },
                                           reload: { reloadNow() }, speak: { Speech.say(store.spokenSummary) },
                                           palette: { PaletteCenter.shared.open(in: NSApp.keyWindow) },
                                           shortcuts: { showShortcuts = true }))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: store.toast)
    }

    /// Projects that still deploy by themselves, over all platforms.
    private var autoOnTotal: Int { Platform.allCases.reduce(0) { $0 + store.autoOn($1).count } }
    /// Someone who used the app before this version has a history: no first start for them.
    private func checkFirstStartOnce() {
        let d = UserDefaults.standard
        guard !firstStartDone, d.object(forKey: "firstStartChecked") == nil else { return }
        d.set(true, forKey: "firstStartChecked")
        let used: Bool = Journal.hasEntries() || d.object(forKey: "lastPlatform") != nil
        if used { firstStartDone = true }
    }

    /// The sheets in two layers: one long chain was too much for the type checker on CI.
    private var withFirstSheets: some View {
        HSplitView {
            chrome.frame(minWidth: Self.chromeMinWidth)
            if browser.docked { AppBrowserView(isDocked: true).frame(idealWidth: 700) }
        }
        .sheet(item: $logItem) { item in BuildLog(store: store, item: item) }
        .sheet(isPresented: $showJournal, onDismiss: { journalKind = nil }) { JournalView(costs: store.costs, initialKind: journalKind) }
        .sheet(isPresented: $showShortcuts) { ShortcutSheet() }.sheet(isPresented: $showPreviews) { PreviewsSheet() }
        .sheet(item: $linkRepoItem) { i in
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Link \(Demo.mask(i.name)) to a repo", "\(Demo.mask(i.name)) mit einem Repo verknüpfen")).font(.headline)
                Text(L("Enter owner/name or the repo's address. This stays on this Mac and only lets Deploy Center show the project's commits; it does not make the project deployable.",
                       "Gib owner/name oder die Adresse des Repos ein. Das bleibt auf diesem Mac und zeigt nur die Commits des Projekts; das Projekt wird dadurch nicht deploybar."))
                    .font(.caption).foregroundStyle(.secondary)
                TextField(L("owner/name", "owner/name"), text: $linkRepoText).textFieldStyle(.roundedBorder)
                    .accessibilityLabel(L("Repo address", "Repo-Adresse"))
                RepoSuggestions(item: i) { linkRepoText = $0; linkRepoError = nil }   // deploys repo-match: repos with a similar name
                if let e = linkRepoError { ErrorText(e) }
                HStack {
                    Spacer()
                    Button(L("Cancel", "Abbrechen")) { linkRepoItem = nil }.keyboardShortcut(.cancelAction)
                    Button(L("Link", "Verknüpfen")) {
                        if let e = store.linkRepo(i, linkRepoText) { linkRepoError = e } else { linkRepoItem = nil }
                    }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(20).frame(width: 400)
        }
        .modifier(RepoDrop(unlinked: { store.observer ? [] : store.allItems.filter { !$0.deployable && $0.repo == nil && !store.isHidden($0) } },
                           link: { i, repo in linkRepoText = repo; linkRepoError = nil; linkRepoItem = i }))
        .nightlyCard()
        .sheet(isPresented: $showFirstStart) { FirstStartView(store: store) }
        .whatsNewSheet()
        .languageNotice(store)
        .onAppear { checkFirstStartOnce() }
        .onChange(of: autoOnTotal + (firstStartDone ? 0 : 1_000_000) + (nothingConnected ? 1 : 0)) { _, _ in
            if FirstStart.due(done: firstStartDone, autoOn: autoOnTotal, nothingConnected: nothingConnected), !Demo.on { showFirstStart = true }
        }
        .sheet(isPresented: $showCosts) {
            if let c = store.costs { CostsSheet(costs: c) }
            else {
                // The costs went away while the sheet opened (a reload failed): say so, never an empty sheet.
                VStack(spacing: 12) {
                    Text(L("No cost data right now", "Gerade keine Kostendaten")).font(.headline)
                    Text(L("Vercel's billing could not be read. Reload and try again.", "Vercels Abrechnung war nicht lesbar. Neu laden und nochmal versuchen."))
                        .font(.caption).foregroundStyle(.secondary)
                    Button(L("Done", "Fertig")) { showCosts = false }.keyboardShortcut(.defaultAction)
                }
                .padding(24).frame(width: 360)
            }
        }
    }

    private var withSheets: some View {
        withFirstSheets
        .sheet(item: $detailItem) { item in ProjectDetail(store: store, item: item, deployCommit: store.observer ? nil : { sha in deployOne(item, sha: sha) },
                                                         previewCommit: store.observer ? nil : { sha in deployOne(item, preview: true, sha: sha) },
                                                         // After the detail sheet is gone, so the log can take its place.
                                                         openLog: { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { logItem = item } })
                // The open project can be continued on the iPhone (Handoff); not in demo mode, which hides names.
                .userActivity(Handoff.type, isActive: !Demo.on) { a in
                    a.title = item.name; a.userInfo = ["project": Handoff.key(item)]
                    a.isEligibleForHandoff = true; a.isEligibleForSearch = false
                }
        }
        .onChange(of: store.pendingAskDeploy?.id, initial: true) { _, _ in
            guard let i = store.pendingAskDeploy else { return }
            store.pendingAskDeploy = nil
            askDeployItem = i
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in SeenHeads.mark(store.allItems) }
        .onChange(of: store.pendingDeploy?.id, initial: true) { _, _ in
            guard let i = store.pendingDeploy else { return }
            store.pendingDeploy = nil
            deployOne(i)
        }
        .onChange(of: store.pendingDeployAll, initial: true) { _, go in
            guard go else { return }
            store.pendingDeployAll = false
            showAllNow = true; onlyChangedNow = true
            // A window just opened for this cannot present its sheet yet.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                // Only platforms with a tab: a ticked project on a switched-off one would deploy unseen.
                providers.compactMap(\.platform).forEach { store.selectChanged($0) }
                if !selectedAll.isEmpty { confirming = true }
            }
        }
        // One question for the footer, a row and the palette; the deploy starts once the sheet is gone.
        .sheet(item: $askDeployItem, onDismiss: {
            let job = retryJob; retryJob = nil
            if let i = confirmedItem { confirmedItem = nil; deployOne(i, sha: job?.sha, clearCache: job?.clearCache ?? false) }
        }) { i in DeployConfirmSheet(items: [i], platforms: false, costNote: store.costNote(for:), marks: store.confirmMarks,
                                     note: MainTexts.confirmNote(sha: retryJob?.sha, clearCache: retryJob?.clearCache ?? false),
                                     onDeploy: { confirmedItem = i }, atHead: retryJob?.sha == nil, onLater: laterAction,
                                     onLastGreen: { item, sha in retryJob = Store.Job(item: item, sha: sha); confirmedItem = item }, critical: { store.isCritical($0) }) }
        .sheet(isPresented: $confirming, onDismiss: {
            if confirmedAll { confirmedAll = false; startDeploy() }
            else if let g = lastGreen { lastGreen = nil; store.deployOne(g.item, preview: false, sha: g.sha) }
            else if previewAfterConfirm { previewAfterConfirm = false; previewScopes.forEach { store.deploySelected($0, preview: true) } }
        }) {
            DeployConfirmSheet(items: selectedAll, platforms: showsAll,
                               costNote: store.costNote(for:),
                               marks: store.confirmMarks,
                               onDeploy: { confirmedKeys = Set(selectedAll.map { Store.key($0) }); confirmedAll = true },
                               onPreview: previewScopes.isEmpty ? nil : { previewAfterConfirm = true },
                               canPreview: { previewScopes.contains($0.platform) },
                               onRemoved: { gone in for i in gone where i.selected { store.toggle(i.platform, i.id) } },
                               atHead: true, onLater: { store.deployLater($0) },
                               onLastGreen: { lastGreen = Store.Job(item: $0, sha: $1) })
        }
        // Each on a view of its own: one long chain of alerts is too much for the type checker.
        .background {
            Color.clear.alert(stopTitle, isPresented: $confirmingStop) {
                Button(L("Keep running", "Weiterlaufen lassen"), role: .cancel) {}
                Button(L("Stop all", "Alles abbrechen"), role: .destructive) { store.cancelAll() }
            } message: {
                Text(stopAllText)
            }
        }
    }

    /// "Tonight" would lose a cleared build cache, so it is not offered then.
    private var laterAction: (([Item]) -> Void)? {
        if retryJob?.clearCache == true { return nil }
        return { store.deployLater($0) }
    }

    /// How many deploys "Stop all" ends (it ends them on every platform).
    private var stopAllText: String {
        let active = allItems.filter { $0.state.isActive }, n = active.count
        return L("\(n) running or waiting \(n == 1 ? "deploy is" : "deploys are") cancelled.",
                 "\(n) \(n == 1 ? "laufender oder wartender Deploy wird" : "laufende oder wartende Deploys werden") abgebrochen.")
            + "\n" + active.map { Demo.mask($0.name) }.sorted().joined(separator: ", ")
    }

    private var dialogs: some View {
        withSheets
        .alert(L("Check after deploy", "Prüfung nach dem Deploy"), isPresented: Binding(get: { pathItem != nil }, set: { if !$0 { pathItem = nil } })) {
            TextField("/health, /api/ping", text: $pathText)
            TextField(L("Text the page must show, or status == ok (optional)", "Text, den die Seite zeigen muss, oder status == ok (optional)"), text: $siteText)
            TextField(L("Before deploying: address that must answer 200 (optional)", "Vor dem Deploy: Adresse, die 200 liefern muss (optional)"), text: $preflightText)
            Button(L("Cancel", "Abbrechen"), role: .cancel) { pathItem = nil }
            Button(L("Save", "Speichern")) { if let i = pathItem { store.saveHealthPaths(i, pathText); store.setSiteText(i, siteText); Preflight.save(preflightText, for: Store.key(i)) }; pathItem = nil }
            Button(L("Save and check now", "Speichern und jetzt prüfen")) { if let i = pathItem { store.saveHealthPaths(i, pathText); store.setSiteText(i, siteText); Preflight.save(preflightText, for: Store.key(i)); Task { await store.checkPathsNow(i) } }; pathItem = nil }
        } message: {
            Text(L("These paths (comma-separated, up to five) are asked once \(shown(pathItem?.name)) is live, instead of the front page. Empty = front page. The text is looked for on the front page; missing, it only warns.",
                   "Diese Pfade (mit Komma getrennt, bis zu fünf) werden abgefragt, sobald \(shown(pathItem?.name)) live ist, statt der Startseite. Leer = Startseite. Der Text wird auf der Startseite gesucht; fehlt er, gibt es nur eine Warnung."))
        }
        .alert(L("Monthly budget", "Monatsbudget"), isPresented: Binding(get: { budgetItem != nil }, set: { if !$0 { budgetItem = nil } })) {
            TextField(L("USD, e.g. 25 or 1,500.50", "USD, z. B. 25 oder 1.500,50"), text: $budgetText)
            Button(L("Cancel", "Abbrechen"), role: .cancel) { budgetItem = nil }
            Button(L("Save", "Speichern")) {
                if let i = budgetItem {
                    let v = Self.parseBudget(budgetText)
                    if v != nil || budgetText.trimmingCharacters(in: .whitespaces).isEmpty { store.setProjectBudget(i, v) }
                    else { store.show(Store.Toast(text: L("That is no amount – the budget is unchanged", "Das ist kein Betrag – das Budget bleibt, wie es war"), ok: false)) }
                }
                budgetItem = nil
            }
        } message: {
            Text(L("USD a month for the builds of \(shown(budgetItem?.name)); a warning comes at 80 % of it, at the week's pace. Empty = none.",
                   "USD im Monat für die Builds von \(shown(budgetItem?.name)); eine Warnung kommt bei 80 % davon, beim Tempo der Woche. Leer = keins."))
        }
        // A sheet, not an alert: a note may have several lines (links, steps).
        .background { Color.clear.sheet(item: $noteItem) { i in noteSheet(i) } }
        // A write to the remembered filter or tab from elsewhere (the menu bar) wins over a
        // session-only setting; the palette's toggle flips what is shown.
        .onChange(of: savedOnlyChanged) { _, _ in onlyChangedNow = nil }
        .onChange(of: savedShowAll) { _, _ in showAllNow = nil }
        // The palette flips the filter that is on screen (through this counter), not only the stored one.
        // Received, not observed: the window does not redraw for every palette request.
        .onReceive(PaletteCenter.shared.$filterToggles.dropFirst()) { _ in onlyChanged.toggle() }
        .onReceive(PaletteCenter.shared.$failedToggles.dropFirst()) { _ in search = SearchQuery.toggledFailed(search) }
        .onReceive(PaletteCenter.shared.$searchRequest.dropFirst()) { search = $0.text }
        .onReceive(PaletteCenter.shared.$windowRequest.dropFirst()) { req in
            switch req.kind {
            case "connect", "connect-vercel", "connect-render":
                // The asked platform, else the first one not connected: its setup screen; else Settings → Platforms.
                if let p = Connection.setupTarget(req.kind, providers.compactMap(\.platform), store.doctor) {
                    select(.provider(p.cli)); forceSetup = p
                } else { store.openSettings(.platforms) }
            case "shortcuts", "previews": if req.kind == "shortcuts" { showShortcuts = true } else { showPreviews = true }
            case "journal": showJournal = true
            case "messages": showMessages = true
            case "firstStart": showFirstStart = true
            case "sample": openWindow(id: "sample")
            case "confirmSelected": showAllNow = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if !selectedAll.isEmpty { confirming = true } }
            default: break
            }
        }
        .onChange(of: collapsedReposRaw) { _, _ in releaseHiddenCursor() }.sortPerTab(showsAll ? "all" : currentId, $sortOrder).collapsedPerTab(showsAll ? "all" : currentId, $collapsedReposRaw)
        .onChange(of: store.pendingShow, initial: true) { _, req in
            guard let req else { return }
            // Exactly this project: "app" as a plain search would also show "app-backend".
            showAllNow = true; onlyChangedNow = false; search = Demo.mask(req.name); exactName = req.name; exactKey = req.key
            store.pendingShow = nil
        }
        .onChange(of: search) { _, s in
            var exact = false
            if let n = exactName { if s != Demo.mask(n) { exactName = nil; exactKey = nil } else { exact = true } }
            searchDebounce?.cancel()
            if s.isEmpty || exact { appliedSearch = s; return }
            searchDebounce = Task {
                try? await Task.sleep(nanoseconds: 120_000_000)
                if !Task.isCancelled { appliedSearch = s }
            }
        }
        .onChange(of: store.settingsRequest) { _, tab in
            guard tab != nil else { return }
            store.settingsRequest = nil
            NSApp.activate(ignoringOtherApps: true); openSettings()
        }
        .alert(L("Nothing new to deploy", "Nichts Neues zu deployen"),
               isPresented: Binding(get: { unchangedItem != nil }, set: { if !$0 { unchangedItem = nil } })) {
            Button(L("Cancel", "Abbrechen"), role: .cancel) { unchangedItem = nil }
            Button(L("Build anyway", "Trotzdem bauen")) { if let i = unchangedItem { deployOne(i) }; unchangedItem = nil }
        } message: {
            Text(L("\(shown(unchangedItem?.name)) is already on the newest commit. A build costs build minutes and changes nothing.",
                   "\(shown(unchangedItem?.name)) ist schon auf dem neuesten Stand. Ein Build kostet Build-Minuten und ändert nichts."))
        }
        .task {
            store.boot()
            // The search field would take the keyboard (and the space bar) at once; ⌘F still gets there.
            try? await Task.sleep(nanoseconds: 200_000_000)
            if search.isEmpty { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
        .alert(L("The deploy window is closed", "Das Deploy-Fenster ist zu"),
               isPresented: Binding(get: { freezeReason != nil }, set: { if !$0 { freezeReason = nil } })) {
            Button(L("Cancel", "Abbrechen"), role: .cancel) { freezeReason = nil; frozenRun = nil }
            Button(L("Deploy anyway…", "Trotzdem deployen …")) {
                freezeReason = nil; forceText = ""
                DispatchQueue.main.async { askingWhy = true }   // one alert after the other
            }
        } message: {
            Text(MainTexts.windowClosed(freezeReason ?? ""))
        }
        .alert(L("Why deploy now?", "Warum jetzt deployen?"), isPresented: $askingWhy) {
            TextField(L("e.g. hotfix for the login page", "z. B. Hotfix für die Login-Seite"), text: $forceText)
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            Button(L("Deploy", "Deployen")) {
                // The script takes a reason starting with "-" for an option.
                let why = String(forceText.trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "-" || $0 == " " })
                guard !why.isEmpty else { frozenRun = nil; return }
                frozenRun?(why); frozenRun = nil
            }
            .disabled(forceText.trimmingCharacters(in: CharacterSet(charactersIn: "- ").union(.whitespacesAndNewlines)).isEmpty)
        } message: {
            Text(L("The reason is written to the deploy history.", "Der Grund steht danach im Deploy-Verlauf."))
        }
        .alert(L("Roll back production?", "Live zurückrollen?"),
               isPresented: Binding(get: { rollbackItem != nil }, set: { if !$0 { rollbackItem = nil } })) {
            Button(L("Cancel", "Abbrechen"), role: .cancel) { rollbackItem = nil }
            Button(L("Roll back", "Zurückrollen"), role: .destructive) { if let i = rollbackItem { store.rollback(i) }; rollbackItem = nil }
        } message: {
            Text(Pins.rollbackMessage(L("\(shown(rollbackItem?.name)) goes back to the deploy that was live before this one.",
                                        "\(shown(rollbackItem?.name)) geht zurück auf den Stand, der davor live war."), item: rollbackItem)
                + (rollbackLine.isEmpty ? "" : "\n\n" + rollbackLine))
        }
        .task(id: rollbackItem?.name) {
            rollbackLine = ""
            if let i = rollbackItem { rollbackLine = await RollbackPreview.load(i) ?? "" }
        }
        .alert(L("Turn off auto-deploy?", "Auto-Deploy ausschalten?"), isPresented: $confirmingOff) {
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            Button(L("Turn off", "Ausschalten")) { Task { await store.turnOffAutoDeploy(offPlatform) } }
        } message: {
            Text(store.autoOn(offPlatform).map { Demo.mask($0.name) }.joined(separator: ", ")
                 + "\n\n"
                 + (offPlatform == .vercel
                    ? L("The Git connection is removed (the repo is remembered here). A push will no longer build. Reconnect any time in the Vercel dashboard.",
                        "Die Git-Verbindung wird getrennt (das Repo merkt sich die App). Ein Push baut nichts mehr. Wieder verbinden geht jederzeit im Vercel-Dashboard.")
                    : L("Auto-deploy is set to Off. A push will no longer build.",
                        "Auto-Deploy wird auf Off gestellt. Ein Push baut nichts mehr.")))
        }
    }

    @AppStorage("compactRows") private var compactHeader = false
    private func header(_ rows: ListRows) -> some View {
        HStack(spacing: 12) {
            // Compact: the tabs move up into the window's toolbar (below).
            if !compactHeader { tabPicker }
            AccountTags(platforms: scopes, listed: store.listAccount)

            // Demo mode is easy to forget (⇧⌘D): say so where the names are.
            if demoMode {
                Text("DEMO").font(.caption.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.purple))
                    .help(L("Demo mode: names are stand-ins. ⇧⌘D turns it off.", "Demo-Modus: Namen sind Platzhalter. ⇧⌘D schaltet ihn aus."))
                    .accessibilityLabel(L("Demo mode is on: names are replaced by stand-ins", "Demo-Modus ist an: Namen sind durch Platzhalter ersetzt"))
                    .accessibilityHint(L("⇧⌘D turns it off", "⇧⌘D schaltet ihn aus"))
            }

            MergesHeadline(store: store, showWaiting: { search = "is:waiting" })   // "today N PRs merged · M live" (Shipped.swift)
            CheckMenu { store.openSettings(.claude, anchor: $0) }   // Codex bug scan and nightly check (CodexScan.swift)
            // The built-in browser with Claude and ChatGPT (AppBrowser), one click from the home screen.
            // Can be switched off under the footer's More menu (it stays while the browser is docked).
            if !hideAIButton || browser.docked {
            Button { browser.toggleDock() } label: {
                HStack(spacing: 5) {
                    Image(systemName: browser.docked ? "sidebar.right" : "globe")
                    Text(L("AI windows", "KI-Fenster") + (browser.tabs.isEmpty ? "" : " (\(browser.tabs.count))")).lineLimit(1)
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(Color.accentColor.opacity(browser.docked ? 0.35 : 0.18)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain).fixedSize()
            .help(L("Shows or hides the browser with Claude and ChatGPT as the right half. Hand a chat to Claude from there.", "Zeigt oder versteckt den Browser mit Claude und ChatGPT als rechte Hälfte. Von dort übergibst du einen Chat an Claude."))
            .accessibilityLabel(L("Browser with Claude and ChatGPT", "Browser mit Claude und ChatGPT"))
            }
            HeaderWindows()   // chat, your list, sign-ins, video and speed mode in one menu (MainWindowParts.swift)
            // A short prompt that fits a narrow field; the examples are in the help button beside it.
            TextField(L("Search", "Suchen"), text: $search, prompt: Text(L("Search", "Suchen")))
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 110)
                .layoutPriority(1)
                .focused($searchFocused).onSubmit { if let h = FeatureHits.first(appliedSearch, store: store) { FeatureSearch.open(h, openSettings: { openSettings() }, openWindow: { openWindow(id: $0) }) } }
                .onExitCommand { search = ""; searchFocused = false }
                // ↓ moves into the list: the first row, or the one highlighted before. ⇥ stays ⇥, so the header can be reached.
                .onKeyPress(.downArrow) { focusList() }
            SearchHelpButton()
            if let typo = SearchQuery(appliedSearch).typo {
                Button(L("Did you mean \(typo.suggestion)?", "Meintest du \(typo.suggestion)?")) {
                    // Only that word, once: not every place where the same letters stand.
                    var words = search.components(separatedBy: " ")
                    if let at = words.firstIndex(of: typo.word) { words[at] = typo.suggestion }
                    search = words.joined(separator: " ")
                }
                .buttonStyle(.link).font(.caption)
            }
            if !appliedSearch.isEmpty {
                let total = rows.listable.count, found = rows.visible.count
                Text("\(found)/\(total)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .help(L("Rows that match the search, of all rows", "Zeilen, die zur Suche passen, von allen Zeilen"))
                    .accessibilityLabel(L("\(found) of \(total) match", "\(found) von \(total) passen"))
            }
            // In a narrow window the three fold into one "More" menu instead of being cut off.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { savedSearchMenu; changedToggle; sortMenu }
                foldedTools
            }
            .layoutPriority(2)

            if scopes.contains(where: { store.fromCache.contains($0) }) {
                Text(L("saved copy", "gespeicherte Kopie")).font(.caption).foregroundStyle(Color.warningText)
                    .help(reloadStamps)
            }

            let busy = scopes.contains { store.loading.contains($0) }
            Button { reloadNow() } label: {
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                else { Image(systemName: "arrow.clockwise") }
            }
            .accessibilityLabel(L("Reload", "Neu laden"))
            .accessibilityValue(reloadStamps)
            // When the lists were read: here, and not as text in the header.
            .help(L("Reload (⌘R)", "Neu laden (⌘R)") + (reloadStamps.isEmpty ? "" : "\n" + reloadStamps))
            .keyboardShortcut("r")
            // Only what is loading is locked: under "All" the other platform can still be reloaded.
            .disabled(scopes.allSatisfy { store.loading.contains($0) })
        }
        .padding(12)
    }

    /// While an operator is being typed ("is:fa"): what it can become, one click each.
    @ViewBuilder private var operatorSuggestions: some View {
        let found = SearchQuery.completions(for: search)
        if !found.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(found, id: \.self) { op in
                        Button(op) { search = SearchQuery.completing(search, with: op) }
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 6)
        }
    }

    /// The platforms at the same time, not one after the other; then the extras.
    private func reloadNow() {
        // A missing login or a failed check: reading the lists would only fail again. Check the access first.
        if store.doctorError != nil || nothingConnected || scopes.contains(where: { setupNeeded($0) != nil }) {
            Task { await store.start() }
            return
        }
        let chosen = scopes.filter { !store.loading.contains($0) }
        guard !chosen.isEmpty else { return }
        Task {
            await withTaskGroup(of: Void.self) { g in for p in chosen { g.addTask { await store.load(p) } } }
            await store.loadExtrasIfDue()
        }
    }

    /// "Updated 14:05", per platform under "All", and whether it is a saved copy.
    private var reloadStamps: String {
        scopes.compactMap { p in
            store.loadedAt[p].map {
                (showsAll ? p.rawValue + ": " : "") + L("updated ", "aktualisiert ") + uiTime($0)
                    + (store.fromCache.contains(p) ? L(" (saved copy, not current)", " (gespeicherte Kopie, nicht aktuell)") : "")
            }
        }.joined(separator: "\n")
            // Fewer refreshes on battery, in Low Power Mode or under load: said, not silent.
            + (PollPace.now > 1 ? L("\nSaving power: refreshes less often", "\nStromsparen: seltener aktualisiert") : "")
    }

    /// No tabs for one provider, a segmented control for two or three, a menu from four on.
    @ViewBuilder private var tabPicker: some View {
        let keys = ProviderTab.shortcuts(tabs).values.sorted()
        let hint = L("Projects with changes waiting", "Projekte mit wartenden Änderungen")
            + (keys.isEmpty ? "" : " (" + keys.map { "⌘\($0)" }.joined(separator: ", ") + ")")
            + "\n" + providers.compactMap(\.platform).map { Self.tabLabel(store, $0) }.joined(separator: "\n")
        switch tabLayout {
        case .hidden:
            EmptyView()
        case .segmented:
            Picker(L("Platform", "Plattform"), selection: tabBinding) {
                ForEach(tabs, id: \.self) { t in Text(tabTitle(t)).tag(t).accessibilityLabel(tabSpoken(t)) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help(hint)
        case .menu:
            Picker(L("Platform", "Plattform"), selection: tabBinding) {
                ForEach(tabs, id: \.self) { t in Text(tabTitle(t)).tag(t).accessibilityLabel(tabSpoken(t)) }
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
            .help(hint)
        }
    }

    /// Problems and offers above the list, most important first. Only the first is always shown;
    /// the others fold away, so the list keeps its room.
    enum Notice: Hashable { case trigger, loadFailed(Platform), setup(Platform), auto(Platform), allowance, github, tools, provider, claude }
    @AppStorage("noticesExpanded") private var noticesExpanded = false
    /// Not one platform is connected: the notices stay open (nothing to fold away behind), no savings or cost bars.
    private var nothingConnected: Bool { Connection.nothingConnected(store.doctor, providers.compactMap(\.platform)) }
    /// A platform whose setup screen is shown although the check says "connected" (a 401/403 asked to connect again).
    @State private var forceSetup: Platform?
    /// A line for a key that does nothing here (instead of a beep); clears itself.
    @State private var keyHintText: String?
    /// "i" on a row: a short look at it.
    @State private var peekItem: Item?
    @State private var previewAfterConfirm = false
    @FocusState private var listFocused: Bool
    /// The "GitHub CLI is not logged in" hint closed: it comes back after 7 days (the budget warning stays).
    @AppStorage("mainGithubHintHiddenAt") private var githubHintHiddenAt = 0.0
    private var githubHintClosed: Bool { Date().timeIntervalSince1970 - githubHintHiddenAt < 7 * 86400 }
    @AppStorage(ClaudeNudge.wantedKey) private var claudeNudge = false
    @AppStorage(ClaudeNudge.dismissedKey) private var claudeNudgeDismissed = false

    private var notices: [Notice] {
        var out: [Notice] = []
        if !activeTriggers.isEmpty || triggerRetry != nil { out.append(.trigger) }
        // Per platform, so on "All" a Vercel problem does not hide Render's list (and the other way round).
        for p in scopes where store.lastLoadError[p] != nil && !errorFillsWindow(p) { out.append(.loadFailed(p)) }
        if showsAll { for p in scopes where setupNeeded(p) != nil { out.append(.setup(p)) } }
        for p in scopes where !store.autoOn(p).isEmpty { out.append(.auto(p)) }
        if !store.activeAllowances.isEmpty { out.append(.allowance) }
        if (!githubHintClosed && (store.ghMissing || store.doctor.map({ $0.githubCli && $0.githubLoggedIn == false }) == true)) || (store.githubBudget?.remaining ?? .max) < 300 { out.append(.github) }
        if !(store.doctor?.missingTools.isEmpty ?? true) { out.append(.tools) }
        if !store.providerIssues.isEmpty && !providerIssuesClosed { out.append(.provider) }
        if ClaudeNudge.visible(wanted: claudeNudge, dismissed: claudeNudgeDismissed) { out.append(.claude) }
        // Alarms first, then warnings, then information; within one weight as listed above.
        let alarms: [Notice] = out.filter { noticeWeight($0) == 2 }
        let warnings: [Notice] = out.filter { noticeWeight($0) == 1 }
        let infos: [Notice] = out.filter { noticeWeight($0) == 0 }
        return alarms + warnings + infos
    }

    /// 2 = an alarm, 1 = a warning, 0 = information.
    private func noticeWeight(_ n: Notice) -> Int {
        switch n {
        case .trigger: return activeTriggers.isEmpty ? 0 : 2   // only the "can't check now" line: information
        case .loadFailed, .auto, .github, .tools, .provider, .allowance: return 1
        case .setup, .claude: return 0
        }
    }

    private func noticeTitle(_ n: Notice) -> String {
        switch n {
        case .trigger: return L("other build triggers", "andere Build-Auslöser")
        case .loadFailed(let p): return L("\(p.rawValue) not loaded", "\(p.rawValue) nicht geladen")
        case .setup(let p): return L("\(p.rawValue) not connected", "\(p.rawValue) nicht verbunden")
        case .auto(let p): return L("auto-deploy on (\(p.rawValue))", "Auto-Deploy an (\(p.rawValue))")
        case .allowance: return L("auto-deploy allowed for a while", "Auto-Deploy vorübergehend erlaubt")
        case .github: return "GitHub"
        case .tools: return L("tools missing", "Werkzeuge fehlen")
        case .provider: return L("provider problem", "Störung beim Anbieter")
        case .claude: return "Claude"
        }
    }

    /// Red for builds that cost money unasked, orange for what needs a look, grey for offers.
    static func noticeLook(_ n: Notice) -> (symbol: String, colour: Color) {
        switch n {
        case .trigger: return ("exclamationmark.triangle.fill", .red)
        case .loadFailed, .github, .provider, .tools: return ("exclamationmark.circle.fill", .orange)
        case .auto, .allowance: return ("dollarsign.circle.fill", .orange)
        case .setup, .claude: return ("info.circle", .secondary)
        }
    }

    /// "Ignore" on a build trigger, with a way back for a slip.
    private func ignore(_ tr: Trigger) {
        ignoredTriggers += (ignoredTriggers.isEmpty ? "" : "\n") + tr.id
        store.show(Store.Toast(text: L("Ignored: \(Self.triggerName(tr.kind))", "Ignoriert: \(Self.triggerName(tr.kind))"), ok: true,
                               undoLabel: L("Undo", "Rückgängig"), undo: {
            ignoredTriggers = ignoredTriggers.split(separator: "\n").map(String.init).filter { $0 != tr.id }.joined(separator: "\n")
        }))
    }

    @ViewBuilder private func notice(_ n: Notice) -> some View {
        switch n {
        case .trigger: triggerBanner
        case .loadFailed(let p): loadFailedBanner(p)
        case .setup(let p): setupBanner(p)
        case .auto(let p): autoBanner(p)
        case .allowance: AllowanceBanner(store: store, allItems: allItems)
        case .github: GitHubBanner(store: store)
        case .tools: toolsBanner
        case .provider: providerBanner
        case .claude: ClaudeNudgeLine()
        }
    }

    @ViewBuilder private var noticeArea: some View {
        let all = notices
        if let first = all.first {
            VStack(spacing: 0) {
                notice(first)
                if all.count > 1 {
                    if noticesExpanded || nothingConnected {
                        ForEach(all.dropFirst(), id: \.self) { n in Divider(); notice(n) }
                    }
                    if !nothingConnected {
                    Divider()
                    Button { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { noticesExpanded.toggle() } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: noticesExpanded ? "chevron.up" : "chevron.down")
                            if !noticesExpanded {
                                // How urgent the folded ones are, without opening them: a symbol and a colour each.
                                ForEach(Array(all.dropFirst()), id: \.self) { n in
                                    let look = noticeWeight(n) == 0 ? ("info.circle", Color.secondary) : Self.noticeLook(n)
                                    Image(systemName: look.0).foregroundStyle(look.1)
                                        .accessibilityHidden(true)
                                }
                            }
                            Text(noticesExpanded ? L("Show fewer notices", "Weniger Hinweise zeigen")
                                 : L("\(all.count - 1) more: ", "\(all.count - 1) weitere: ") + all.dropFirst().map(noticeTitle).joined(separator: " · "))
                                .lineLimit(1)
                            Spacer()
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 12).padding(.vertical, 5).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(L("Shows or hides the other notices", "Zeigt oder verbirgt die anderen Hinweise"))
                    }
                }
            }
        }
    }

    @ViewBuilder private var triggerBanner: some View {
        let triggers = activeTriggers
        if !triggers.isEmpty {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(.red).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Something else still starts builds", "Etwas anderes startet noch Builds")).font(.headline)
                    ForEach(showAllTriggers ? triggers : Array(triggers.prefix(6))) { tr in
                        HStack(spacing: 6) {
                            Text("• \(Self.triggerName(tr.kind)): " + Demo.scrub("\(tr.where) – \(tr.detail)", items: allItems)
                                 + "  →  " + Self.triggerFix(tr.kind)).font(.caption).textSelection(.enabled)
                            // Known and wanted (a nightly workflow, say): it stops being an alarm.
                            Button(L("Ignore", "Ignorieren")) { ignore(tr) }
                                .buttonStyle(.link).font(.caption)
                        }
                    }
                    if triggers.count > 6 {
                        Button(showAllTriggers ? L("Show fewer", "Weniger zeigen") : L("Show \(triggers.count - 6) more", "\(triggers.count - 6) weitere zeigen")) { showAllTriggers.toggle() }
                            .buttonStyle(.link).font(.caption)
                    }
                    // The last read failed: this list is an older one.
                    if let s = store.staleNote("triggers") { Text(s).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
            }
            .modifier(BannerStyle(fill: ground(.red, 0.1), spoken: L("Alert", "Alarm"), vertical: 12))
        } else if let r = triggerRetry {
            Label(L("Build triggers can't be checked right now (\(r.detail.split(separator: " ").first ?? "") reads failed); next try on the next refresh.",
                    "Prüfung der Build-Auslöser gerade nicht möglich (\(r.detail.split(separator: " ").first ?? "") Abrufe gescheitert); neuer Versuch beim nächsten Aktualisieren."),
                  systemImage: "arrow.clockwise.circle").font(.caption).foregroundStyle(.secondary)
        }
    }

    /// A status page of Vercel, Render or GitHub reports a problem.
    @ViewBuilder private var providerBanner: some View {
        if !store.providerIssues.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "bolt.horizontal.circle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                Text(L("Problem at the provider: ", "Störung beim Anbieter: ") + store.providerIssues.joined(separator: " · "))
                    .font(.caption).textSelection(.enabled)
                Spacer()
                ForEach(store.statusLinks.filter { p in store.providerIssues.contains { $0.hasPrefix(p.label + ":") } }, id: \.label) { p in
                    Button(L("\(p.label) status", "Status \(p.label)")) { SafeLink.open(p.url) }.buttonStyle(.link).font(.caption)
                }
                Button { closedIssuesRaw = Self.issuesKey(store.providerIssues) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help(L("Close until it changes", "Schließen, bis sich etwas ändert"))
                    .accessibilityLabel(L("Close until it changes", "Schließen, bis sich etwas ändert"))
            }
            .modifier(BannerStyle(fill: ground(.orange, 0.08), spoken: L("Warning", "Warnung")))
        }
    }

    /// A budget typed the local way: "1.500", "1,5", "1 500,50". Plain digits with one separator only;
    /// "1e3", "inf", "nan" and negatives are refused (nil = no budget).
    static func parseBudget(_ text: String) -> Double? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{202F}", with: "").replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: " ", with: "")
        guard !t.isEmpty, t.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }) else { return nil }
        let dot = t.filter { $0 == "." }.count, comma = t.filter { $0 == "," }.count
        if dot > 0 && comma > 0 {
            // The last separator is the decimal one.
            let dec: Character = (t.lastIndex(of: ".")! > t.lastIndex(of: ",")!) ? "." : ","
            let grp: Character = dec == "." ? "," : "."
            t = t.replacingOccurrences(of: String(grp), with: "").replacingOccurrences(of: String(dec), with: ".")
        } else if dot + comma > 0 {
            let sep: Character = dot > 0 ? "." : ","
            let parts = t.split(separator: sep, omittingEmptySubsequences: false)
            let groups = parts.count > 2 || (parts.count == 2 && parts[1].count == 3 && !parts[0].isEmpty && parts[0].count <= 3 && parts[0] != "0")
            if groups { t = parts.joined() } else { t = t.replacingOccurrences(of: String(sep), with: ".") }
        }
        guard let v = Double(t), v.isFinite, v >= 0 else { return nil }
        return v
    }

    /// What the confirmation's Deploy does: inside a closed deploy window it asks first.
    private func startDeploy() {
        // Freeze what was confirmed: the ticks may change while the owner check or the window
        // check waits, and exactly these projects go out.
        let chosen = scopes
        let frozen = confirmedKeys.isEmpty ? Set(selectedAll.map { Store.key($0) }) : confirmedKeys
        let count = frozen.count
        guard !startingDeploy else { return }
        startingDeploy = true
        let critical = allItems.contains { frozen.contains(Store.key($0)) && store.isCritical($0) }
        let restore = {
            chosen.forEach { p in
                store.clearSelection(p)
                for i in store.items[p] ?? [] where frozen.contains(Store.key(i)) && !i.selected { store.toggle(p, i.id) }
            }
        }
        Task {
            defer { startingDeploy = false }
            guard await OwnerCheck.confirmLive(count, critical: critical) else { return }
            guard await store.preflightOK(allItems.filter { frozen.contains(Store.key($0)) }) else { return }
            if let w = await store.deployWindow(), w.denied {
                frozenRun = { why in restore(); store.deploySelected(chosen, force: why) }
                freezeReason = w.reason ?? ""; return
            }
            restore()
            store.deploySelected(chosen)
        }
    }

    private var stopTitle: String {
        let n = allItems.filter { $0.state.isActive }.count
        return L("Stop \(plural(n, "deploy", "deploys"))?", "\(plural(n, "Deploy", "Deploys")) abbrechen?")
    }

    /// One project (row menu, retry, palette, a commit in the details): the same way as the ticked
    /// ones – a closed deploy window asks first. A red CI never holds it back. A preview
    /// is not live, the script lets it through the window as well.
    func deployOne(_ item: Item, preview: Bool = false, sha: String? = nil, clearCache: Bool = false) {
        guard !preview else { store.deployOne(item, preview: true, sha: sha, clearCache: clearCache); return }
        Task {
            if let w = await store.deployWindow(), w.denied {
                frozenRun = { why in store.deployOne(item, preview: false, sha: sha, clearCache: clearCache, force: why) }
                freezeReason = w.reason ?? ""; return
            }
            store.deployOne(item, preview: false, sha: sha, clearCache: clearCache, windowChecked: true)
        }
    }

    /// `deploys doctor` says perl or curl is missing: without perl no log goes to Claude (it cannot
    /// be masked), without curl no platform answers.
    @ViewBuilder private var toolsBanner: some View {
        let missing = store.doctor?.missingTools ?? []
        if !missing.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "wrench.and.screwdriver").foregroundStyle(.orange).accessibilityHidden(true)
                Text(MainTexts.missingTools(missing))
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if missing.contains("curl") {
                    CopyButton(title: L("Copy xcode-select --install", "xcode-select --install kopieren")) { "xcode-select --install" }.controlSize(.small)
                    Button(L("Run in Terminal", "Im Terminal ausführen")) { TerminalRun.open("xcode-select --install") }.controlSize(.small)
                }
            }
            .modifier(BannerStyle(fill: ground(.orange, 0.08), spoken: L("Warning", "Warnung")))
        }
    }
    /// The platforms the platform chip cycles through; only under "All": on one tab it would empty the list.
    private var chipPlatforms: [String] { showsAll ? providers.compactMap(\.platform).map(\.cli) : [] }

    /// One line over the list: what waits to go live (and the saving, when known), and the build costs
    /// as one number that opens the chart.
    @ViewBuilder private var quickFilters: some View {
        if !allItems.isEmpty {
            QuickFilterBar(search: $search, items: scopes.flatMap { store.items[$0] ?? [] }.filter { !store.isHidden($0) },
                           platforms: chipPlatforms,
                           assignGroup: { key, name in ProjectGroups.setKey(key, name); store.objectWillChange.send() })
        }
    }

    @ViewBuilder private var summaryBar: some View {
        // The tab's own count; under "All" the sum of its platforms.
        let w = store.waiting(for: scopes)
        // On a tab: what waits on the other platforms, so "everything is live" is never said wrongly.
        let elsewhere = showsAll ? 0 : store.waiting.projects - w.projects
        let costs = scopes.contains(.vercel) && !nothingConnected ? store.costs : nil
        // A list that failed or still loads says nothing about what waits there.
        // ("Saved" has one place: the ledger's "saved since <date>" in the Savings line, IDEEN-NACHTRAG 13.)
        let line = w.projects == 0 && elsewhere == 0 && listsIncomplete ? MainTexts.incomplete
            : waitingSummary(w, elsewhere: elsewhere, here: platform?.rawValue, total: scopes.flatMap { store.items[$0] ?? [] }.filter { !store.isHidden($0) }.count, doubt: store.liveDoubt(scopes))
        // With a platform connected the line stays: the disk and load pills live in it.
        if !nothingConnected || w.projects > 0 || elsewhere > 0 || w.openPRs > 0 || costs != nil || (sessionsOn && (sessionsMon.snapshot?.totals.done ?? 0) > 0) {
            HStack(spacing: 8) {
                if w.projects > 0 || elsewhere > 0 {
                    // The tab stays when it has changes of its own; else "All" shows where they are.
                    Button { showWaiting() } label: {
                        // The chevron says it is a button, like the costs on the right.
                        HStack(spacing: 4) {
                            Text(line).font(.callout.weight(.medium)).lineLimit(1)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(line + "\n" + summaryHelp(w))
                    .accessibilityHint(L("Shows the projects with changes", "Zeigt die Projekte mit Änderungen")).layoutPriority(1)
                    WaitingTrend(history: store.history)
                    NextUpButton(items: store.allItems.filter { !store.isHidden($0) })
                } else {
                    Text(line).font(.callout.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)   // before the pills: what waits is the line's message
                        .help([line, summaryHelp(w)].filter { !$0.isEmpty }.joined(separator: "\n"))
                }
                FailureAlarm(sortOrder: $sortOrder)
                Spacer()
                // The performance guard: how full this Mac is, with its panel (PerfGuard.swift).
                // Free disk space with its button (DiskSpace.swift).
                DiskPill()
                KeepAwakePill()   // Mac kept awake (KeepAwake.swift)
                DesktopSessionsPill()   // finished Claude sessions (DesktopSessionsBadge.swift)
                PerfPill()
                if let c = costs {
                    Button { showCosts = true } label: {
                        HStack(spacing: 4) {
                            // The amount stays; the label gives way when the bar is full.
                            Text(L("Builds, 7 days", "Builds, 7 Tage")).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                            Text(uiMoney(c.week)).monospacedDigit().lineLimit(1).fixedSize().layoutPriority(2)
                            // The last read failed: an older number, said as such.
                            if let s = store.staleNote("costs") { Text("· " + s).font(.caption).foregroundStyle(Color.warningText) }
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).font(.callout)
                    .help(L("Vercel build costs of the last 7 days. Click for the chart.", "Vercel-Build-Kosten der letzten 7 Tage. Klick zeigt das Diagramm."))
                    .accessibilityLabel(L("Vercel builds, last 7 days: ", "Vercel-Builds, letzte 7 Tage: ") + uiMoney(c.week))
                    .accessibilityHint(L("Opens the costs", "Öffnet die Kosten"))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(ground(.secondary, 0.06))
        }
    }

    /// A platform that is set up, but whose list is missing, old or failed.
    private var listsIncomplete: Bool {
        let ready = providers.compactMap(\.platform).filter { store.canLoad($0) }
        return ready.isEmpty || ready.contains {
            store.lastLoadError[$0] != nil || store.loadError[$0] != nil || store.loadedAt[$0] == nil || store.fromCache.contains($0)
        }
    }

    /// The summary's click. It empties the search, so a search that was there can be had back.
    private func showWaiting() {
        let before = (search: search, changed: onlyChangedNow, all: showAllNow)
        let filteredBefore = onlyChanged
        onlyChangedNow = true; search = ""
        if scopes.allSatisfy({ store.changedCount($0) == 0 }) { showAllNow = true }
        let cleared = !before.search.trimmingCharacters(in: .whitespaces).isEmpty
        guard cleared || !filteredBefore else { return }
        let said = cleared ? L("Search cleared", "Suche geleert") : L("Showing changed projects only", "Nur Projekte mit Änderungen")
        store.show(Store.Toast(text: said, ok: true, undoLabel: L("Undo", "Rückgängig"), undo: {
            onlyChangedNow = before.changed; showAllNow = before.all; search = before.search
        }))
    }

    /// The rest of what the old banner said, for the tooltip.
    private func summaryHelp(_ w: Store.Waiting) -> String {
        var lines: [String] = []
        if w.projects > 0 {
            lines.append(L("\(w.commits) \(w.commits == 1 ? "commit" : "commits") in \(w.projects) \(w.projects == 1 ? "project" : "projects"), merged and not live",
                           "\(w.commits) \(w.commits == 1 ? "Commit" : "Commits") in \(w.projects) \(w.projects == 1 ? "Projekt" : "Projekten"), gemergt und nicht live"))
            let all = store.waiting.projects
            if !showsAll, let p = platform, all != w.projects {
                lines.append(L("On \(p.rawValue); \(all) over all platforms", "Auf \(p.rawValue); \(all) über alle Plattformen"))
            }
        }
        if w.openPRs > 0 {
            lines.append(L("\(w.openPRs) more \(w.openPRs == 1 ? "PR is" : "PRs are") still open (not merged)",
                           "\(w.openPRs) weitere \(w.openPRs == 1 ? "PR ist" : "PRs sind") noch offen (nicht gemergt)"))
        }
        if store.costs?.saving(today: CostsSheet.today()) != nil || store.costs?.saved(today: CostsSheet.today()) != nil {
            lines.append(L("What auto-deploy being off saved: see the Savings line (saved since the date it went off)",
                           "Was das Ausschalten von Auto-Deploy gespart hat: siehe Zeile „Ersparnis“ (gespart seit dem Datum)"))
        }
        if w.projects > 0 { lines.append(L("Click to show them", "Klicken zeigt sie")) }
        return lines.joined(separator: "\n")
    }

    /// What a platform still needs before its list can be read; nil when it is ready.
    private func setupNeeded(_ p: Platform) -> String? {
        guard let d = store.doctor, d.jq else { return nil }
        switch p {
        case .vercel:
            if d.vercelCli && !d.vercelApi { return L("The Vercel CLI is too old.", "Die Vercel-CLI ist zu alt.") }
            if !d.vercelLoggedIn { return L("Vercel is not connected.", "Vercel ist nicht verbunden.") }
        case .render:
            if !d.renderKey { return L("Render is not connected (no API key).", "Render ist nicht verbunden (kein API-Key).") }
        }
        return nil
    }

    /// A failed read takes the whole window only on its own tab and with nothing to show;
    /// otherwise the last good list stays and the error is a notice above it.
    private func errorFillsWindow(_ p: Platform) -> Bool {
        !showsAll && p == platform && (store.items[p] ?? []).isEmpty
    }

    /// A script error in words a person can act on; nil when it is not a known kind.
    static func friendlyError(_ raw: String, _ platform: String) -> String? {
        let m = raw.lowercased()
        // Whole words only: a project called "offline-first" or "timeout-service" is not a network error.
        let word = { (w: String) in m.range(of: "(?<![\\w-])\(w)(?![\\w-])", options: .regularExpression) != nil }
        if m.contains("invalid json") || m.contains("jq: error") || m.contains("parse error") {
            return L("\(platform)'s answer could not be read. Try again in a moment.", "Die Antwort von \(platform) war nicht lesbar. Gleich nochmal versuchen.")
        }
        if m.contains("timed out") || word("timeout") || m.contains("etimedout") || m.contains("no answer within") {
            return L("\(platform) did not answer in time.", "\(platform) hat nicht rechtzeitig geantwortet.")
        }
        if m.contains("could not resolve host") || m.contains("network is unreachable") || word("offline") || m.contains("connection refused")
            || m.contains("enotfound") || m.contains("eai_again") || m.contains("econnrefused") || m.contains("fetch failed") {
            return L("No connection to \(platform). Is the Mac online?", "Keine Verbindung zu \(platform). Ist der Mac online?")
        }
        // Status codes as words around them, so "4013" in some id is not taken for a 401.
        let code = { (n: String) in m.contains("http \(n)") || m.contains("status \(n)") || m.contains("code \(n)") || m.contains(" \(n) ") || m.hasPrefix("\(n) ") }
        if code("401") || word("unauthorized") || m.contains("not logged in") {
            return L("\(platform) refused the login. Connect it again.", "\(platform) lehnt die Anmeldung ab. Bitte neu verbinden.")
        }
        // Signed in, but not allowed: missing team rights or single sign-on, a new login does not help.
        if code("403") || word("forbidden") {
            return L("\(platform) does not allow this. Check your rights in the team (or its single sign-on).",
                     "\(platform) erlaubt das nicht. Prüfe deine Rechte im Team (oder dessen Single Sign-on).")
        }
        if code("500") || code("502") || code("503") || code("504") || word("bad gateway") || m.contains("service unavailable") {
            return L("\(platform) has a problem on its side. Try again later.", "\(platform) hat gerade selbst eine Störung. Später nochmal versuchen.")
        }
        if code("429") || m.contains("rate limit") {
            return L("\(platform) asks to slow down (rate limit). Try again later.", "\(platform) bremst (Rate-Limit). Später nochmal versuchen.")
        }
        return nil
    }

    /// "Vercel could not be loaded (09:12) – showing the list from 09:02": its own function, as one
    /// expression in the banner it was too long for the type checker on CI.
    private func loadFailedTitle(_ p: Platform, at: Date) -> String {
        let head: String = L("\(p.rawValue) could not be loaded", "\(p.rawValue) konnte nicht geladen werden")
        let when: String = " (" + uiTime(at) + ")"
        guard let shown = store.loadedAt[p] else { return head + when }
        let tail: String = L(" – showing the list ", " – zu sehen ist der ") + StaleList.asOf(shown, now: Date())
        return head + when + tail
    }

    /// The script's own words, for a bug report: folded away, copyable, next to the log.
    private func errorDetails(_ raw: String) -> some View {
        DisclosureGroup(L("Details", "Details")) {
            VStack(alignment: .leading, spacing: 4) {
                Text(raw).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    CopyButton(title: L("Copy the error", "Fehler kopieren")) { LogTools.maskSecrets(raw) }
                    Button(L("Open the error log", "Fehlerprotokoll öffnen")) {
                        Log.reveal()
                    }
                }
                .controlSize(.small)
            }
        }
        .font(.caption)
    }

    @ViewBuilder private func loadFailedBanner(_ p: Platform) -> some View {
        if let f = store.lastLoadError[p] {
            let raw = Demo.scrub(f.message, items: allItems)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    // "as of 12 min ago" moves on with the clock.
                    TimelineView(.everyMinute) { _ in
                        Text(loadFailedTitle(p, at: f.at))
                            .font(.callout.weight(.medium))
                    }
                    if let nice = Self.friendlyError(f.message, p.rawValue) {
                        Text(nice).font(.caption).foregroundStyle(.secondary)
                    }
                    errorDetails(raw)
                }
                Spacer()
                if store.loading.contains(p) { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                else {
                    if Connection.needsReconnect(f.message) {
                        Button(L("Connect again", "Neu verbinden")) { select(.provider(p.cli)); forceSetup = p }
                            .help(Connection.reconnectHelp(p))
                    }
                    Button(L("Reload", "Neu laden")) { Task { await store.load(p) } }
                        .help(L("Load the list of \(p.rawValue) again; until then the rows are grey", "Die Liste von \(p.rawValue) neu laden; bis dahin sind die Zeilen grau"))
                }
            }
            .modifier(BannerStyle(fill: ground(.orange, 0.08), spoken: L("Warning", "Warnung"), vertical: 8))
        }
    }

    @ViewBuilder private func setupBanner(_ p: Platform) -> some View {
        if let why = setupNeeded(p) {
            HStack(spacing: 10) {
                Image(systemName: "link.circle").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(why).font(.callout)
                Spacer()
                Button(L("Set up", "Einrichten")) { select(.provider(p.cli)) }
                    .accessibilityLabel(L("Set up \(p.rawValue)", "\(p.rawValue) einrichten"))
                if providers.count > 1 {
                    Button(L("Don't use", "Nicht verwenden")) { Task { await store.switchProvider(p.cli, on: false) } }
                        .buttonStyle(.link)
                        .accessibilityLabel(L("Don't use \(p.rawValue)", "\(p.rawValue) nicht verwenden"))
                }
            }
            .modifier(BannerStyle(fill: ground(.secondary, 0.08), spoken: L("Note", "Hinweis")))
        }
    }

    @ViewBuilder private func autoBanner(_ p: Platform) -> some View {
        let on = store.autoOn(p)
        if !on.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "dollarsign.circle.fill").font(.title2).foregroundStyle(.orange).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text((on.count == 1 ? L("1 project builds on every push", "1 Projekt baut bei jedem Push") : L("\(on.count) projects build on every push", "\(on.count) Projekte bauen bei jedem Push"))
                         + (showsAll ? " (\(p.rawValue))" : ""))
                        .font(.headline)
                    Text(L("Every push costs build minutes. Turn it off and deploy here when you want.",
                           "Jeder Push kostet Build-Minuten. Ausschalten und hier deployen, wann du willst."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Turn off auto-deploy …", "Auto-Deploy ausschalten …")) { offPlatform = p; confirmingOff = true }
                    .buttonStyle(.borderedProminent).tint(.orange)
                    .disabled(store.observer || store.turningOff.contains(p))
            }
            .modifier(BannerStyle(fill: ground(.orange, 0.1), spoken: L("Warning", "Warnung"), vertical: 12))
        }
    }

    @ViewBuilder private func content(_ rows: ListRows) -> some View {
        let visible = rows.visible
        // With lists on screen a failed check is a banner above them, not the whole window.
        if let err = store.doctorError, scopes.allSatisfy({ (store.items[$0] ?? []).isEmpty }) {
            Setup(title: L("Something is missing", "Etwas fehlt"),
                  text: Self.friendlyError(err, "Deploy Center") ?? err, commands: [], details: Demo.scrub(err, items: allItems)) {
                await store.recheckSetup { _ in true }
            }
        } else if store.doctor == nil && scopes.allSatisfy({ (store.items[$0] ?? []).isEmpty }) {
            CheckingAccessView { Task { await store.start() } }
        } else if let d = store.doctor, !d.jq {
            let hasBrew = TerminalRun.hasBrew
            Setup(title: L("jq is missing", "jq fehlt"),
                  text: hasBrew
                    ? L("Deploy Center needs the small tool jq. Install it with Homebrew:", "Deploy Center braucht das kleine Werkzeug jq. Installieren mit Homebrew:")
                    : L("Deploy Center needs the small tool jq, and Homebrew is not installed. Get Homebrew first (brew.sh), then install jq:",
                        "Deploy Center braucht das kleine Werkzeug jq, und Homebrew ist nicht installiert. Hole zuerst Homebrew (brew.sh), dann installiere jq:"),
                  commands: ["brew install jq"], link: hasBrew ? nil : (L("Open brew.sh", "brew.sh öffnen"), TerminalRun.brewSite)) {
                await store.recheckSetup { $0.jq }
            }
        } else if showsAll && nothingConnected {
            NothingConnectedView(store: store, platforms: providers.compactMap(\.platform), others: providers.filter { $0.platform == nil },
                                 show: { select(.provider($0)) }) { select(.provider($0.cli)) }
        } else if !showsAll && platform == nil {
            // A platform the app has no own loader for: its list from the script, to read.
            OtherPlatformList(id: currentId, label: currentLabel)
        } else if !showsAll, platform == .vercel, let d = store.doctor, d.vercelCli, !d.vercelApi {
            Setup(title: L("Update the Vercel CLI", "Vercel-CLI aktualisieren"),
                  text: L("Your Vercel CLI is too old (it has no `vercel api`).", "Deine Vercel-CLI ist zu alt (ihr fehlt `vercel api`)."),
                  commands: ["npm i -g vercel@latest"]) { await store.recheckSetup { $0.vercelApi } }
        } else if !showsAll, platform == .vercel, let d = store.doctor, !d.vercelLoggedIn || forceSetup == .vercel {
            let steps = VercelSteps(cli: d.vercelCli, npm: d.npm != false, brew: TerminalRun.hasBrew)
            Setup(title: L("Connect Vercel", "Vercel verbinden"), text: steps.text, commands: steps.commands, link: steps.link,
                  back: forceSetup == .vercel ? { forceSetup = nil } : nil) {
                forceSetup = nil
                return await store.recheckSetup { $0.vercelLoggedIn }
            }
        } else if !showsAll, platform == .render, let d = store.doctor, !d.renderKey || forceSetup == .render {
            RenderKeySetup(store: store, onSaved: { forceSetup = nil }, back: forceSetup == .render ? { forceSetup = nil } : nil)
        } else if let p = platform, errorFillsWindow(p), let err = store.lastLoadError[p]?.message ?? store.loadError[p] {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange).accessibilityHidden(true)
                Text(L("Could not load \(p.rawValue)", "\(p.rawValue) konnte nicht geladen werden")).font(.headline)
                Text(Self.friendlyError(err, p.rawValue) ?? Demo.scrub(err, items: allItems)).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
                errorDetails(Demo.scrub(err, items: allItems)).frame(maxWidth: 420)
                if store.loading.contains(p) { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                else {
                    HStack {
                        if Connection.needsReconnect(err) {
                            Button(L("Connect again", "Neu verbinden")) { forceSetup = p }.buttonStyle(.borderedProminent)
                        }
                        Button(L("Try again", "Nochmal versuchen")) { Task { await store.load(p) } }
                    }
                }
            }
            .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if scopes.contains(where: { store.loading.contains($0) }) && scopes.allSatisfy({ (store.items[$0] ?? []).isEmpty }) {
            SkeletonRows(label: L("Loading \(scopes.map(\.rawValue).joined(separator: ", ")) …", "Lade \(scopes.map(\.rawValue).joined(separator: ", ")) …"))
        } else if visible.isEmpty && (onlyChanged || !appliedSearch.isEmpty) {
            let inScope = scopes.flatMap { store.items[$0] ?? [] }
            // Nothing waits here, but maybe on another tab: say where, instead of "everything is live".
            let elsewhere = appliedSearch.isEmpty ? providers.compactMap(\.platform).filter { !scopes.contains($0) && store.changedCount($0) > 0 } : []
            // Parsed once, not once per hidden project.
            let terms = SearchQuery(appliedSearch).terms, doubt = store.liveDoubt(scopes)
            let hiddenHits = appliedSearch.isEmpty ? 0 : inScope.filter { store.isHidden($0)
                && { name in terms.allSatisfy { Row.matches(name, $0) } }(Demo.on ? Demo.mask($0.name) : $0.name) }.count
            VStack(spacing: 8) {
                Image(systemName: !appliedSearch.isEmpty ? "magnifyingglass" : doubt != nil ? "questionmark.circle" : elsewhere.isEmpty ? "checkmark.seal.fill" : "checkmark.circle").font(.system(size: 34)).accessibilityHidden(true)
                    .foregroundStyle(appliedSearch.isEmpty && elsewhere.isEmpty && doubt == nil ? Color.good : .secondary)
                // A list that failed or still loads says nothing about what waits there.
                let incomplete = appliedSearch.isEmpty && scopes.contains { store.lastLoadError[$0] != nil || store.loadError[$0] != nil || store.loading.contains($0) }
                Text(!appliedSearch.isEmpty ? L("Nothing matches “\(appliedSearch)”", "Nichts passt zu „\(appliedSearch)“")
                     : incomplete ? MainTexts.incomplete
                     : elsewhere.isEmpty ? doubt ?? (Calendar.current.component(.hour, from: Date()) >= 18
                                            ? L("Everything is live. Enjoy your evening.", "Alles ist live. Schönen Feierabend.")
                                            : L("Everything is live", "Alles ist live"))
                     : L("Nothing waits on \(currentLabel)", "Bei \(currentLabel) wartet nichts"))
                    .font(.headline).multilineTextAlignment(.center).padding(.horizontal, 24)
                // "Everything is live" as of when?
                if appliedSearch.isEmpty, !incomplete, let at = scopes.compactMap({ store.loadedAt[$0] }).min() {
                    Text(L("As of ", "Stand ") + uiTime(at)).font(.caption).foregroundStyle(.secondary)
                }
                if appliedSearch.isEmpty, !incomplete, elsewhere.isEmpty, doubt == nil { LiveBalanceNote() }
                ForEach(elsewhere, id: \.self) { p in
                    let n = store.changedCount(p)
                    Button(L("\(plural(n, "project waits", "projects wait")) on \(p.rawValue)", "\(plural(n, "Projekt wartet", "Projekte warten")) bei \(p.rawValue)")) {
                        select(.provider(p.cli))
                    }
                    .buttonStyle(.link)
                }
                if let hint = SearchFilter.demoRepoHint(SearchQuery(appliedSearch)) {
                    Text(hint).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 24)
                }
                OffTabHint(count: appliedSearch.isEmpty ? 0 : store.offTabMatches(terms))
                if hiddenHits > 0 {
                    Text(L("\(hiddenHits) hidden \(hiddenHits == 1 ? "project matches" : "projects match") (\(SettingsTab.projects.path))",
                           "\(hiddenHits) \(hiddenHits == 1 ? "ausgeblendetes Projekt passt" : "ausgeblendete Projekte passen") (\(SettingsTab.projects.path))"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    if incomplete { Button(L("Reload", "Neu laden")) { reloadNow() } }
                    if !appliedSearch.isEmpty { Button(L("Clear the search", "Suche leeren")) { search = "" } }
                    if onlyChanged { Button(L("Show all projects", "Alle Projekte zeigen")) { onlyChanged = false } }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visible.isEmpty && scopes.flatMap({ store.items[$0] ?? [] }).filter({ store.isHidden($0) }).isEmpty {
            EmptyAccountView(store: store, scopes: scopes)
        } else if visible.isEmpty {
            let hiddenHere = scopes.flatMap { store.items[$0] ?? [] }.filter { store.isHidden($0) }.count
            VStack(spacing: 8) {
                Image(systemName: "eye.slash").font(.system(size: 34)).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(L("All projects here are hidden", "Alle Projekte hier sind ausgeblendet")).font(.headline)
                Text(L("\(hiddenHere) hidden. Show them again in \(SettingsTab.projects.path).", "\(hiddenHere) ausgeblendet. Wieder zeigen unter \(SettingsTab.projects.path)."))
                    .font(.caption).foregroundStyle(.secondary)
                Button(L("Open Settings", "Einstellungen öffnen")) { store.openSettings(.projects) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // One lookup table per render instead of a search through all projects per row.
            let costRows = Dictionary((store.costs?.projects ?? []).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
            let complete = store.costs?.buildsComplete == true
            let found = SearchQuery(appliedSearch).text
            let failedLists = Set(store.lastLoadError.keys)
            // Over all projects once, not once per row.
            let team = Row.severalDeployers(among: store.items.values.lazy.flatMap { $0 }.map(\.lastBy))
            // Made once for all rows (RowMenu.swift).
            let act: RowAct = { perform($0, $1) }
            let pinnedOrder: () -> [String] = { pinnedKeys() }
            // One timer for the whole list: "3 minutes ago" in every row moves on once a minute.
            TimelineView(.everyMinute) { _ in
            ScrollViewReader { proxy in
            // The list's selection is a keyboard highlight (↑/↓), not the ticks: space ticks, return opens.
            List(selection: $cursor) {
                ForEach(RepoGroup.groups(visible)) { g in
                    if g.showsHeader, let repo = g.repo {
                        Section {
                            if !collapsedRepos.contains(repo) {
                                let repeated = RepoGroup.repeated(g.items)
                                ForEach(g.items) { item in row(item, costRows, complete, found, failedLists, team: team, act, pinnedOrder, repeated: repeated.contains(Store.key(item))) }
                            }
                    } header: {
                            repoHeader(repo, g.items)
                        }
                    } else {
                        ForEach(g.items) { item in row(item, costRows, complete, found, failedLists, team: team, act, pinnedOrder) }
                    }
                }
                let parked = sortOrder == "waiting" && appliedSearch.isEmpty ? rows.listable.filter { !store.isPinned($0) && ParkedRows.parks($0) }.count : 0
                if parked > 0 { ParkedToggle(count: parked, shown: $showParked) }
            }
            .listStyle(.inset)
            // Right click shows the row's menu, a double click opens its details.
            .contextMenu(forSelectionType: String.self) { keys in
                if let i = ListKeys.item(keys.first, in: visible) { rowMenu(i, act) }
            } primaryAction: { keys in
                if let i = ListKeys.item(keys.first, in: visible), ListKeys.canOpen(i) { detailItem = i }
            }
            .modifier(StateRotors(rows: rows.shown))
            .focused($listFocused)
            .onKeyPress(.space) { keyTick() }
            .onKeyPress(.return) { keyOpen() }
            .onKeyPress(characters: CharacterSet(charactersIn: "i")) { press in
                guard press.modifiers.isEmpty, let i = ListKeys.item(cursor, in: visible) else { return .ignored }
                peekItem = i; return .handled
            }
            .sheet(item: $peekItem) { PeekSheet(item: $0) }
            // J / K move the highlight like ↓ / ↑; G goes live with the highlighted row, after the usual question.
            .onKeyPress(characters: CharacterSet(charactersIn: "jkg/")) { press in
                guard press.modifiers.isEmpty else { return .ignored }
                if press.characters == "/" { searchFocused = true; return .handled }
                if press.characters == "g" { keyDeploy(); return .handled }
                guard let key = ListKeys.step(from: cursor, in: shownRows, forward: press.characters == "j") else { return .ignored }
                cursor = key
                if let i = shownRows.first(where: { Store.key($0) == key }) { proxy.scrollTo(i.id) }
                return .handled
            }
            .onKeyPress(.escape) {
                guard EscapeClear.applies(search: search, onlyChanged: onlyChanged) else { return .ignored }
                // The search first; a second Esc turns "Changed only" off.
                if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { onlyChanged = false } else { search = "" }
                return .handled
            }
            .onKeyPress(keys: [.downArrow, .upArrow]) { press in
                guard press.modifiers.contains(.option), press.modifiers.isDisjoint(with: [.command, .control]) else { return .ignored }
                return keyJump(forward: press.key == .downArrow, waiting: press.modifiers.contains(.shift), proxy)
            }
            // ⌘L: the build log of the highlighted row. A hidden button, so the shortcut works without a menu item.
            .background {
                Button(L("Build log of the highlighted row", "Build-Log der hervorgehobenen Zeile")) { keyLog() }
                    .keyboardShortcut("l", modifiers: .command)
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Pin or unpin the highlighted row", "Hervorgehobene Zeile anheften oder lösen")) { keyPin() }
                    .keyboardShortcut("p", modifiers: [.command, .option, .shift])   // ⌥⌘P opens the performance window
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Note of the highlighted row", "Notiz der hervorgehobenen Zeile")) { keyNote() }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Open the site of the highlighted row", "Seite der hervorgehobenen Zeile öffnen")) { keySite() }
                    .keyboardShortcut("o", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Copy the summary of the highlighted row", "Zusammenfassung der hervorgehobenen Zeile kopieren")) { keySummary() }
                    .keyboardShortcut("s", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Open the repo of the highlighted row", "Repo der hervorgehobenen Zeile öffnen")) { keyRepo() }
                    .keyboardShortcut("g", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Check the site of the highlighted row now", "Seite der hervorgehobenen Zeile jetzt prüfen")) { keyCheck() }
                    .keyboardShortcut("k", modifiers: [.command, .option, .shift])   // ⌥⌘K is the palette's global hot key
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Copy the site address of the highlighted row", "Seiten-Adresse der hervorgehobenen Zeile kopieren")) { keyAddress() }
                    .keyboardShortcut("c", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Open the highlighted row in its own window", "Hervorgehobene Zeile in eigenem Fenster öffnen")) { keyWindow() }
                    .keyboardShortcut("e", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Show the waiting commits of the highlighted row", "Wartende Commits der hervorgehobenen Zeile zeigen")) { keyCommits() }
                    .keyboardShortcut("u", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Copy the live commit of the highlighted row", "Live-Commit der hervorgehobenen Zeile kopieren")) { keySha() }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Copy the repo address of the highlighted row", "Repo-Adresse der hervorgehobenen Zeile kopieren")) { keyRepoAddress() }
                    .keyboardShortcut("a", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Pages to check after deploy for the highlighted row", "Seiten für die Prüfung nach dem Deploy der hervorgehobenen Zeile")) { keyPages() }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Monthly budget of the highlighted row", "Monatsbudget der hervorgehobenen Zeile")) { keyBudget() }
                    .keyboardShortcut("b", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Turn Critical on or off for the highlighted row", "Kritisch der hervorgehobenen Zeile ein- oder ausschalten")) { keyCritical() }
                    .keyboardShortcut("x", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Deploy the highlighted row (asks first)", "Hervorgehobene Zeile deployen (fragt vorher)")) { keyDeploy() }
                    .keyboardShortcut(.return, modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Cancel the deploy of the highlighted row", "Deploy der hervorgehobenen Zeile abbrechen")) { keyCancel() }
                    .keyboardShortcut(".", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Build the highlighted failed row again", "Hervorgehobene fehlgeschlagene Zeile nochmal bauen")) { keyRetry() }
                    .keyboardShortcut("r", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Hide the highlighted row", "Hervorgehobene Zeile ausblenden")) { keyHide() }
                    .keyboardShortcut("h", modifiers: [.command, .control])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Open the dashboard of the highlighted row", "Dashboard der hervorgehobenen Zeile öffnen")) { keyDashboard() }
                    .keyboardShortcut("d", modifiers: [.command, .option, .shift])   // ⌥⌘D is the system's Dock hiding
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Copy the waiting commits of the highlighted row", "Wartende Commits der hervorgehobenen Zeile kopieren")) { keyCopyCommits() }
                    .keyboardShortcut("v", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Copy the error of the highlighted row", "Fehler der hervorgehobenen Zeile kopieren")) { keyCopyError() }
                    .keyboardShortcut("l", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Copy the note of the highlighted row", "Notiz der hervorgehobenen Zeile kopieren")) { keyCopyNote() }
                    .keyboardShortcut("j", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                Button(L("Copy the name of the highlighted row", "Namen der hervorgehobenen Zeile kopieren")) { keyCopyName() }
                    .keyboardShortcut("y", modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            }
            }
            }
        }
    }

    /// The row the keyboard highlight is on (`Store.key`).
    @State private var cursor: String?
    private func keyTick() -> KeyPress.Result {
        guard let i = ListKeys.item(cursor, in: visible), ListKeys.canTick(i) else { return .ignored }
        tick(i); return .handled
    }
    /// ⌥↓ / ⌥↑: the highlight jumps to the next / previous failed row shown (collapsed groups skipped);
    /// with ⇧ to the next / previous row that waits to go live.
    private func keyJump(forward: Bool, waiting: Bool, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let shown = shownRows
        let target = waiting ? ListKeys.waitingTarget(from: cursor, in: shown, forward: forward)
                             : FailedJump.target(from: cursor, in: shown, forward: forward)
        guard let key = target,
              let i = shown.first(where: { Store.key($0) == key }) else { return .ignored }
        cursor = key
        proxy.scrollTo(i.id)
        return .handled
    }
    private func keyLog() {
        guard let i = ListKeys.item(cursor, in: visible), ListKeys.canShowLog(logs: store.provider(i.platform)?.caps.logs) else { keyHint(); return }
        logItem = i
    }
    private func keyPin() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        store.togglePin(i)
        store.show(Store.Toast(text: ListKeys.pinToast(name: i.name, pinned: store.isPinned(i)), ok: true))
    }
    private func keyNote() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        noteText = ListKeys.noteDraft(store.note(i)); noteItem = i
    }
    private func keySite() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        if let u = ListKeys.siteURL(i) { SafeLink.open(u) } else { keyHint() }
    }
    private func keySummary() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        copyAndSay(DeployConfirm.line(i, platform: true), ListKeys.summaryToast(name: Demo.mask(i.name)))
    }
    private func keyRepo() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        if let u = ListKeys.repoURL(i, demo: Demo.on) { SafeLink.open(u) } else { keyHint() }
    }
    private func keyCheck() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        if ListKeys.canCheckSite(i) { Task { await store.checkSiteNow(i) } } else { keyHint() }
    }
    private func keyAddress() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        guard let a = ListKeys.siteAddress(i, demo: Demo.on) else { keyHint(); return }
        copyAndSay(a, ListKeys.addressToast(name: i.name))
    }
    /// Copies and says so.
    private func copyAndSay(_ text: String, _ message: String) {
        Pasteboard.copy(text)
        store.show(Store.Toast(text: message, ok: true))
    }
    private func keyWindow() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        if let k = ListKeys.windowKey(i) { openWindow(id: "project", value: k) } else { keyHint() }
    }
    private func keyCommits() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        if let u = ListKeys.waitingCommitsURL(i) { SafeLink.open(u) } else { keyHint() }
    }
    private func keySha() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        guard let sha = ListKeys.liveSha(i, demo: Demo.on) else { keyHint(); return }
        copyAndSay(sha, ListKeys.shaToast(name: i.name, sha: sha))
    }
    private func keyRepoAddress() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        guard let a = ListKeys.repoAddress(i, demo: Demo.on) else { keyHint(); return }
        copyAndSay(a, ListKeys.addressToast(name: i.name))
    }
    private func keyPages() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        pathText = store.healthPath(i); siteText = store.siteText(i); preflightText = Preflight.saved().own[Store.key(i)] ?? ""; pathItem = i
    }
    private func keyBudget() {
        guard let i = ListKeys.item(cursor, in: visible), ListKeys.canEditBudget(i) else { keyHint(); return }
        budgetText = ListKeys.budgetDraft(store.projectBudget(i)); budgetItem = i
    }
    private func keyCritical() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        store.toggleCritical(i)
        store.show(Store.Toast(text: ListKeys.criticalToast(name: Demo.mask(i.name), critical: store.isCritical(i)), ok: true))
    }
    /// Instead of a beep (which says nothing, and nothing at all to VoiceOver): a short line and an announcement.
    private func releaseHiddenCursor() {
        let folded = RepoGroup.groups(visible).filter { g in g.showsHeader && g.repo.map { collapsedRepos.contains($0) } == true }
        if folded.contains(where: { $0.items.contains { Store.key($0) == cursor } }) { cursor = nil }
    }
    private func keyHint() {
        let t = ListKeys.item(cursor, in: visible) == nil
            ? L("No row is highlighted. Choose one with ↑ / ↓ first.", "Keine Zeile markiert. Wähle zuerst eine mit ↑ / ↓.")
            : L("That is not available for this row.", "Das gibt es für diese Zeile nicht.")
        keyHintText = t
        AccessibilityNotification.Announcement(t).post()
        Task { try? await Task.sleep(nanoseconds: 3_500_000_000); if keyHintText == t { keyHintText = nil } }
    }
    /// ⌥⌘↩: deploy the highlighted row, always after the question (a keystroke must not start a paid build).
    private func keyDeploy() {
        guard let i = ListKeys.item(cursor, in: visible), ListKeys.canDeploy(i, observer: store.observer) else { keyHint(); return }
        askDeployItem = i
    }
    /// ⌥⌘R: build a failed row again, after the same question (a failed preview starts again at once, as from its row).
    private func keyRetry() {
        guard let i = ListKeys.item(cursor, in: visible), ListKeys.canRetry(i, observer: store.observer) else { keyHint(); return }
        retryRow(i, ask: true)
    }
    /// Repeats what failed: a preview stays a preview, a rollback goes to its question, a deploy keeps
    /// its commit and cache setting.
    func retryRow(_ item: Item, ask: Bool) {
        switch store.failedAttempt(item) {
        case .rollback: rollbackItem = item
        case .deploy(let job) where job.preview: store.retry([job])
        case let attempt:
            var job: Store.Job?
            if case .deploy(let j)? = attempt { job = j }
            if ask { retryJob = job; askDeployItem = item }
            else { deployOne(item, sha: job?.sha, clearCache: job?.clearCache ?? false) }
        }
    }
    /// ⌥⌘.: stop the running deploy of the highlighted row.
    private func keyCancel() {
        guard let i = ListKeys.item(cursor, in: visible), ListKeys.canCancel(i) else { keyHint(); return }
        store.cancel(i)
    }
    /// ⌃⌘H: hide the highlighted row (with Undo), as "Hide" in its menu.
    private func keyHide() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        if i.selected { store.toggle(i.platform, i.id) }
        store.hideWithUndo(i)
    }
    private func focusList() -> KeyPress.Result {
        let rows = shownRows
        guard !rows.isEmpty else { return .ignored }
        if ListKeys.item(cursor, in: rows) == nil { cursor = rows.first.map(Store.key) }
        searchFocused = false; listFocused = true
        return .handled
    }
    private func keyDashboard() {
        guard let i = ListKeys.item(cursor, in: visible), let d = ListKeys.dashboard(i) else { keyHint(); return }
        switch d {
        case .address(let u): SafeLink.open(u)
        case .vercel:
            Task {
                do { _ = try await Tool.run(["open", i.id, "--dashboard"], timeout: 30) }
                catch { store.show(Store.Toast(text: Tool.shorten(error.localizedDescription), ok: false)) }
            }
        }
    }
    private func keyCopyCommits() {
        guard let i = ListKeys.item(cursor, in: visible), let text = Row.waitingCopy(i) else { keyHint(); return }
        copyAndSay(text, ListKeys.commitsToast(name: Demo.mask(i.name)))
    }
    private func keyCopyError() {
        guard let i = ListKeys.item(cursor, in: visible), let text = ListKeys.errorText(i) else { keyHint(); return }
        copyAndSay(text, L("Error copied", "Fehler kopiert"))
    }
    private func keyCopyNote() {
        guard let i = ListKeys.item(cursor, in: visible), let n = ListKeys.noteCopy(store.note(i), demo: Demo.on) else { keyHint(); return }
        copyAndSay(n, L("Note copied", "Notiz kopiert"))
    }
    private func keyCopyName() {
        guard let i = ListKeys.item(cursor, in: visible) else { keyHint(); return }
        let n = ListKeys.nameCopy(i, demo: Demo.on)
        copyAndSay(n, ListKeys.nameToast(n))
    }
    private func keyOpen() -> KeyPress.Result {
        guard let i = ListKeys.item(cursor, in: visible), ListKeys.canOpen(i) else { return .ignored }
        detailItem = i; return .handled
    }

    /// Searches kept by the person (one per line), e.g. `is:failed host:render`. Only text; nothing runs.
    @AppStorage("savedSearches") private var savedSearchesRaw = ""
    @AppStorage(SavedSearches.barKey) private var savedBar = false
    @State private var savedCounts = SavedCounts()
    private var savedSearches: [String] { SavedSearches.parse(savedSearchesRaw) }

    @ViewBuilder private var savedSearchItems: some View {
        let current = search.trimmingCharacters(in: .whitespaces)
        if !current.isEmpty && !savedSearches.contains(current) {
            Button(L("Save this search", "Diese Suche speichern")) {
                let before = savedSearchesRaw, full = savedSearches.count >= SavedSearches.limit
                savedSearchesRaw = SavedSearches.adding(current, to: before)
                guard full else { return }
                store.show(Store.Toast(text: L("The oldest saved search was dropped", "Die älteste gespeicherte Suche ist herausgefallen"), ok: true,
                                       undoLabel: L("Undo", "Rückgängig"), undo: { savedSearchesRaw = before }))
            }
        }
        // Each with how many rows it would show now (IDEEN-21 9), with "Changed only" as it is.
        // Counted once per state of the list, not on every redraw (and twice under ViewThatFits).
        let counts = savedCounts.counts(savedSearches, key: "\(store.itemsVersion)|\(onlyChanged)|\(showsAll)|\(scopes)|\(store.hidden.count)|\(Demo.on)|\(SeenHeads.revision)") {
            SearchFilter.count(listable, query: $0, note: { store.note($0) }, marks: { store.searchMarks($0, SearchJournal.recent()) })
        }
        ForEach(Array(savedSearches.enumerated()), id: \.element) { n, q in
            Button(SearchFilter.title(q, count: counts[q] ?? 0) + (n < 9 ? "   ⌃⌘\(n + 1)" : "")) { search = q }
        }
        if !savedSearches.isEmpty {
            Divider()
            Toggle(L("Show as a bar above the list", "Als Leiste über der Liste zeigen"), isOn: $savedBar)
            Menu(L("Remove a saved search", "Gespeicherte Suche entfernen")) {
                ForEach(savedSearches, id: \.self) { q in
                    Button(q, role: .destructive) { savedSearchesRaw = SavedSearches.removing(q, from: savedSearchesRaw) }
                }
            }
        }
        if current.isEmpty && savedSearches.isEmpty {
            Text(L("Type a search (e.g. is:failed platform:render), then save it here", "Suche eintippen (z. B. is:failed platform:render) und hier speichern"))
        }
    }

    /// ⌃⌘1 … ⌃⌘9: the first nine saved searches, with the menu closed too.
    private var savedSearchKeys: some View {
        ForEach(Array(savedSearches.prefix(9).enumerated()), id: \.element) { n, q in
            Button(q) { search = q }
                .keyboardShortcut(KeyEquivalent(Character("\(n + 1)")), modifiers: [.command, .control])
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    private var savedSearchMenu: some View {
        Menu {
            savedSearchItems
        } label: {
            Image(systemName: "bookmark")
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help(L("Saved searches", "Gespeicherte Suchen"))
        .accessibilityLabel(L("Saved searches", "Gespeicherte Suchen"))
    }

    private func isMerged(_ a: RowAutofix?) -> Bool { if case .merged = a { return true } else { return false } }

    /// The repo above its projects; its menu ticks all of them that can go live.
    private func repoHeader(_ repo: String, _ items: [Item]) -> some View {
        let tickable = items.filter { $0.releasable && $0.hasNewCommits && !$0.state.isActive && !$0.selected }
        let failedTickable = tickable.filter { Row.keyFigure($0) == .failed }
        let collapsed = collapsedRepos.contains(repo)
        let favorite = RepoFavorites.isFavorite(repo, favoriteRepos)
        let alias = RepoFavorites.alias(repo, repoAliases)
        let summary: String = " · " + Self.repoSummary(items) + GroupAge.text(items)
        let shownName: String = Demo.mask(alias ?? repo)
        let fullName: String = alias == nil ? Demo.mask(repo) : shownName + " (" + Demo.mask(repo) + ")"
        let icon: String = favorite ? "star.fill" : (collapsed ? "chevron.right" : "chevron.down")
        let iconColor: Color = favorite ? .yellow : .secondary
        let hint: String = favorite ? L("Favourite: always open, on top", "Favorit: immer offen, ganz oben")
            : (collapsed ? L("Show the projects of this repo", "Projekte dieses Repos zeigen") : L("Hide the projects of this repo", "Projekte dieses Repos ausblenden"))
        return HStack {
            Button { if !favorite { toggleCollapsed(repo) } } label: {
                HStack(spacing: 4) {
                    Image(systemName: icon).font(.caption2).frame(width: 10).foregroundStyle(iconColor)
                    Text(shownName + summary).font(.caption.weight(.semibold)).lineLimit(1)
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(fullName + summary + "\n" + hint)
            .accessibilityLabel(collapsed ? L("Expand repository \(Demo.mask(repo))", "Repository \(Demo.mask(repo)) aufklappen")
                                          : L("Collapse repository \(Demo.mask(repo))", "Repository \(Demo.mask(repo)) zuklappen"))
            Spacer()
            if let hint = HeaderRules.partsHint(items) {
                Label(hint, systemImage: "scissors").font(.caption).foregroundStyle(Color.warningText).lineLimit(1)
                    .help(L("A lot waits at once. Deploying in parts finds a problem sooner and makes a rollback smaller.", "Es wartet sehr viel auf einmal. In Teilen deployen findet ein Problem früher und macht einen Rollback kleiner."))
            }
            if !failedTickable.isEmpty && failedTickable.count < tickable.count && !store.observer {
                Button(L("Tick \(failedTickable.count) failed", "\(failedTickable.count) fehlgeschlagene anhaken")) {
                    failedTickable.forEach { store.toggle($0.platform, $0.id) }
                }
                .buttonStyle(.link).font(.caption)
                .help(L("Ticks only the projects of this repo whose last deploy failed", "Hakt nur die Projekte dieses Repos an, deren letzter Deploy fehlgeschlagen ist"))
            }
            if !tickable.isEmpty && !store.observer {
                Button(L("Tick \(tickable.count) waiting", "\(tickable.count) wartende anhaken")) {
                    tickable.forEach { store.toggle($0.platform, $0.id) }
                }
                .buttonStyle(.bordered).controlSize(.small).font(.caption)
                .help(L("Ticks every project of this repo with changes waiting", "Hakt alle Projekte dieses Repos mit wartenden Änderungen an"))
            } else if items.contains(where: \.selected) && !store.observer {
                Button(L("Untick the group", "Gruppe abhaken")) {
                    items.filter(\.selected).forEach { store.toggle($0.platform, $0.id) }
                }
                .buttonStyle(.link).font(.caption)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Repository \(Demo.mask(repo)), ", "Repository \(Demo.mask(repo)), ") + Self.repoSummary(items))
        .contextMenu {
            // Not in demo mode: the real repo name must not be typed into the search there.
            if !Demo.on && !repo.contains(" ") {
                Button(L("Show only this repo", "Nur dieses Repo zeigen")) { search = "repo:" + repo }
            }
            if let first = items.first, let r = first.repo, !Demo.on, let u = URL(string: GitHost.web(r)) {
                Button(L("Open the repo on \(GitHost(first).name)", "Repo auf \(GitHost(first).name) öffnen")) { SafeLink.open(u) }
            }
            if !Demo.on, let u = items.lazy.filter(\.hasNewCommits).compactMap(\.compareURL).first {
                Button(L("Compare the waiting commits", "Wartende Commits vergleichen")) { SafeLink.open(u) }
            }
            if !favorite { Button(collapsed ? L("Expand", "Aufklappen") : L("Collapse", "Zuklappen")) { toggleCollapsed(repo) } }
            Divider()
            Button(favorite ? L("Remove from favourites", "Aus Favoriten entfernen") : L("Mark as favourite (always open, on top)", "Als Favorit markieren (immer offen, oben)")) { toggleFavorite(repo) }
            Button(L("Rename …", "Umbenennen …")) { askAlias(repo) }
            if alias != nil {
                Button(L("Show the repo name again", "Wieder Repo-Namen zeigen")) {
                    repoAliasesRaw = RepoFavorites.encodeAliases(RepoFavorites.setAlias("", for: repo, in: repoAliases))
                }
            }
            if !store.observer {
                Button(L("Save as deploy group …", "Als Deploy-Gruppe speichern …")) { DeployGroupSave.ask(repo: repo, items: items, store: store) }
            }
        }
    }

    /// Repo headers the user folded, remembered across launches (one repo per line).
    @AppStorage("collapsedRepos") private var collapsedReposRaw = ""
    /// A favourite repo is never folded.
    private var collapsedRepos: Set<String> {
        RepoFavorites.unfavoritedCollapsed(Set(collapsedReposRaw.split(separator: "\n").map(String.init)), favorites: favoriteRepos)
    }
    /// Favourite repos (RepoGroup.key, one per line): always open, on top.
    @AppStorage("favoriteRepos") private var favoriteReposRaw = ""
    private var favoriteRepos: Set<String> { RepoFavorites.parse(favoriteReposRaw) }
    private func toggleFavorite(_ repo: String) {
        var f = favoriteRepos, k = RepoGroup.key(repo)
        if f.contains(k) { f.remove(k) } else { f.insert(k) }
        favoriteReposRaw = RepoFavorites.encode(f)
    }
    /// Alias names for repo headers, as JSON {repo key: name}.
    @AppStorage("repoAliases") private var repoAliasesRaw = "{}"
    private var repoAliases: [String: String] { RepoFavorites.parseAliases(repoAliasesRaw) }
    private func askAlias(_ repo: String) {
        let a = NSAlert()
        a.messageText = L("Rename repository", "Repository umbenennen")
        a.informativeText = L("A name shown instead of \(Demo.mask(repo)). Empty shows the repo name again.",
                              "Ein Name, der statt \(Demo.mask(repo)) erscheint. Leer zeigt wieder den Repo-Namen.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = RepoFavorites.alias(repo, repoAliases) ?? ""
        field.placeholderString = Demo.mask(repo)
        a.accessoryView = field
        a.addButton(withTitle: L("Save", "Speichern")); a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        repoAliasesRaw = RepoFavorites.encodeAliases(RepoFavorites.setAlias(field.stringValue, for: repo, in: repoAliases))
    }
    private func toggleCollapsed(_ repo: String) {
        var s = collapsedRepos
        if s.contains(repo) { s.remove(repo) } else {
            s.insert(repo)
            // No key command on a row that is out of sight.
            if RepoGroup.groups(visible).contains(where: { $0.showsHeader && $0.repo == repo && $0.items.contains { Store.key($0) == cursor } }) { cursor = nil }
        }
        collapsedReposRaw = s.sorted().joined(separator: "\n")
    }

    /// The pinned rows as they are on screen.
    private func pinnedKeys() -> [String] { shownRows.filter { store.isPinned($0) }.map { Store.key($0) } }

    private func row(_ item: Item, _ costRows: [String: Costs.Project], _ complete: Bool, _ found: String,
                     _ failedLists: Set<Platform>, team: Bool, _ act: @escaping RowAct, _ pinnedOrder: @escaping () -> [String],
                     repeated: Bool = false) -> some View {
        // A local: a closure that names `self.store` would hold a copy of the whole view.
        let store = self.store
        let c = item.platform == .vercel ? costRows[item.name] : nil
        // Worked out once per row; the row and its background both need it.
        let fix = store.autofixState(item)
        return Row(item: item, showPlatform: showsAll, sharedChanges: repeated,
            deployedBy: Row.teamDeployer(item.lastBy, several: team), cost: c?.build,
            perBuild: complete ? c.flatMap { p in p.builds.flatMap { $0 > 0 ? p.build / Double($0) : nil } } : nil,
            pinned: store.isPinned(item), note: store.note(item),
            showDetails: item.repo == nil ? nil : { act(.detail, item) },
            // No log button where the platform has no build logs (Netlify, say): it would only fail.
            showLog: store.provider(item.platform)?.caps.logs == false ? nil : { act(.log, item) },
            onCancel: { store.cancel(item) },
            onRetry: item.releasable && !store.observer ? { act(.retry, item) } : nil,
            readOnly: store.observer,
            usualMinutes: store.usualMinutes(item), queueText: store.queueText(item), waitWhy: store.waitReason(item), waitFix: store.waitFix(item), blocker: item.state == .queued ? store.blocker(item) : nil,
            onShowBlocker: { if let b = store.blocker(item) { store.show(b) } }, earlierError: Row.earlierError(item), loadHover: item.repo != nil && item.hasNewCommits ? { await WaitingHover.load(item, budgetRemaining: store.githubBudget?.remaining) } : nil,
            onLinkRepo: !item.deployable && item.repo == nil && !store.observer ? { act(.linkRepo(""), item) } : nil, search: found,
            autofix: fix, autofixFire: fix == nil ? nil : store.autofixFire(item), allowedUntil: store.allowance(item)?.expiresAt,
            autofixBusy: store.autofixBusy(item),
            onAutofix: store.canFixWithClaude(item) ? { Task { await store.fixWithClaude(item) } } : nil,
            // Asks about this project only, as "Deploy …" in its menu: the other ticked rows stay ticked and out of it.
            onDeployMerged: item.releasable && !store.observer && !item.state.isActive ? { act(.deployMerged, item) } : nil,
            onPromote: item.staged != nil && !store.observer && !item.state.isActive ? { store.promote(item) } : nil,
            onUnpause: item.paused && item.platform == .vercel && !store.observer ? { store.unpause(item) } : nil, onRedeploy: ListKeys.canDeploy(item, observer: store.observer) ? { store.pendingAskDeploy = item } : nil,
            onDismissAutofix: AgentChips.dismissable(fix) ? { store.dismissAutofix(item) } : nil,
            mainRedSince: item.platform == .vercel ? store.autofix?.mainRed[item.name] : nil,
            colorTag: store.projectColor(item), unread: SeenHeads.isNew(item), symbol: ProjectSymbol.of(item),
            slower: store.buildSlowdown(item), slowerTimes: store.buildSlowdownTimes(item)) { act(.tick, item) }
            .accessibilityActions { Self.spokenRowActions(RowMenuModel(item: item, store: store, confirmSingle: confirmSingle, act: act)) }
            // A merged fix waits for a click: the row stands out until it is live.
            .listRowBackground(isMerged(fix) ? ground(Color.good, 0.12) : nil)
            // From a list that could not be loaded again: grey (no colour, the text keeps its contrast).
            .saturation(StaleList.greyed(item.platform, failed: failedLists, loadedAt: store.loadedAt) ? 0 : 1)
            .tag(Store.key(item))
            // Drag a row onto a group chip above the list to put it in that group (ProjectGroups).
            .draggable(RowDrag.make(item))
            // Pinned rows are sorted by dragging one onto another.
            .modifier(PinDrop(key: Store.key(item), pinned: store.isPinned(item), shown: pinnedOrder))
    }

    /// The saved copy may be hours old; tick from what is true now. If reading it again failed,
    /// the error is on screen and the copy is all there is.
    private var waitsForFreshList: Bool { scopes.contains { store.fromCache.contains($0) && store.loadError[$0] == nil } }

    /// ⌘A: where somebody types (search, docked browser) it selects the text, as everywhere; otherwise it ticks what changed.
    private func selectAllCommand() {
        if searchFocused || SelectAllTarget.isText(NSApp.keyWindow?.firstResponder) { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil); return }
        guard !waitsForFreshList else { return }
        // Only what the list shows: not hidden, not filtered away by the search (one rule, Store.isWaiting).
        let keys = Set(shownRows.map(Store.key))
        for p in scopes { store.selectChanged(p, only: keys) }
    }

    /// Ticked projects on platforms that can build a preview.
    private var previewScopes: [Platform] {
        scopes.filter { store.provider($0)?.caps.preview == true && !store.selected($0).isEmpty }
    }

    /// Ticked, but not on screen (another filter, a folded repo).
    private func hiddenTickedItems(_ shown: [Item]) -> [Item] {
        let keys = Set(shown.map(Store.key))
        return selectedAll.filter { !keys.contains(Store.key($0)) }
    }

    /// " · 2 Vercel, 1 Render" beside the count, when more than one platform is ticked.
    private var platformSplit: String {
        let per = scopes.map { (name: $0.rawValue, n: store.selected($0).count) }.filter { $0.n > 0 }
        return per.count > 1 ? " · " + per.map { "\($0.n) \($0.name)" }.joined(separator: ", ") : ""
    }

    /// "≈ $0.40" and the split per platform, for the deploy button's tooltip.
    private var goLiveSplit: String {
        let per = scopes.map { (name: $0.rawValue, n: store.selected($0).count) }.filter { $0.n > 0 }
        let split = per.map { "\($0.n) \($0.name)" }.joined(separator: ", ")
        let cost = Store.selectionCost(perBuild: selectedAll.map { $0.platform == .vercel ? store.costs?.perBuild($0.name) : nil })
        return cost.isEmpty ? split : split + " · " + cost
    }

    private func footer(_ rows: ListRows) -> some View {
        let count = selectedAll.count
        let changedHere = scopes.map { Self.changedShown(store, $0) }.reduce(0, +)
        return HStack {
            TickedCount(items: selectedAll, onRemove: { store.toggle($0.platform, $0.id) }) {
            Text(nothingConnected ? Connection.footerHint
                 : count == 0 && store.observer ? L("Observer mode: nothing is deployed from here", "Beobachter-Modus: von hier wird nichts deployt")
                 : count == 0 ? L("Tick the projects that should go live", "Projekte anhaken, die live gehen sollen")
                            : L("\(count) ticked", "\(count) angehakt") + platformSplit)
                .foregroundStyle(.secondary).lineLimit(1)
                .help((count > 0 ? L("\(count) ticked", "\(count) angehakt") + "\n" : "")
                      + L("Shift-click ticks everything between the last tick and this one", "Mit ⇧-Klick wird alles zwischen dem letzten Haken und diesem angehakt"))
            }
            FixTickNote(items: selectedAll, untick: { store.toggle($0.platform, $0.id) })
            TickSetsMenu(selected: selectedAll, all: scopes.flatMap { store.items[$0] ?? [] }.filter { !store.isHidden($0) },
                         onTick: { for i in $0 { store.toggle(i.platform, i.id) } })
            QueueLeftNote(items: allItems, parallel: store.maxParallel, usual: { store.usualMinutes($0) })
            BatchProgressNote(store: store)
            // Ticks out of sight go along with a deploy: say so, with a way back to them.
            let hiddenTicks = HiddenTicks.count(selected: selectedAll, visible: rows.shown)
            if hiddenTicks > 0 {
                // A list to look at and untick; the search stays unless "Show them in the list" is picked.
                TickedCount(items: hiddenTickedItems(rows.shown), onRemove: { store.toggle($0.platform, $0.id) },
                            onShow: { search = ""; onlyChanged = false; expandTicked() }) {
                    Text(HiddenTicks.text(hiddenTicks) + L(" · Show", " · Zeigen"))
                        .font(.caption).foregroundStyle(Color.accentColor).lineLimit(1)
                        .help(HiddenTicks.text(hiddenTicks) + "\n" + L("They are deployed too.", "Sie werden mit deployt."))
                }
            }
            // How long these builds usually take, before the button is pressed (IDEEN-19 9).
            if count > 0, let usual = TickedBuild.text(selectedAll.map { store.usualMinutes($0) }) {
                Text(usual).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .help(usual + "\n" + L("The usual build time of each ticked project, from the builds this Mac has seen",
                            "Übliche Build-Zeit je angehaktem Projekt, aus den Builds, die dieser Mac gesehen hat"))
            }
            FreezeNote(reply: $store.freezeReply)
            ThrottleNotice()
            if !store.loading.isEmpty { SlowReadNote() }
            PollStamp(loadedAt: scopes.compactMap { store.loadedAt[$0] }.min(), budgetLow: store.githubBudgetLow, refresh: reloadNow)
            // In power-saving mode the line above says it already.
            if PollPace.now <= 1, !store.githubBudgetLow, let at = scopes.compactMap({ store.loadedAt[$0] }).min() {
                ReadStamp(at: at, minutes: store.effectiveRefreshMinutes).padding(.leading, 8)
            }
            // What these builds cost, before the button is pressed (an average build of the week each).
            let cost = Store.selectionCost(perBuild: selectedAll.map { $0.platform == .vercel ? store.costs?.perBuild($0.name) : nil })
            if count > 0, !cost.isEmpty {
                Text(cost).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .help(cost + "\n" + L("About what the ticked builds cost, an average build of the week each (Vercel only)",
                            "Ungefähr, was die angehakten Builds kosten, je ein Durchschnitts-Build der Woche (nur Vercel)"))
            }
            // Ticks on another tab still count there: say they exist.
            let elsewhere = providers.compactMap(\.platform).filter { !scopes.contains($0) }.map { p in (p, store.selected(p).count) }.filter { $0.1 > 0 }
            ForEach(elsewhere, id: \.0) { p, n in
                Button(L("+\(n) on \(p.rawValue)", "+\(n) auf \(p.rawValue)")) { select(.provider(p.cli)) }
                    .buttonStyle(.link).font(.caption)
                    .help(L("Ticked on another tab", "Auf einem anderen Tab angehakt"))
            }
            Spacer()
            PRsDeadCheckLine(); PRsLastRunLine(); ClaudeAccountChip()
            if !store.observer, scopes.contains(where: { p in (store.items[p] ?? []).contains { $0.state.isActive } }) {
                Button(L("Stop all deploys (\(allItems.filter { $0.state.isActive }.count)) …", "Alle Deploys stoppen (\(allItems.filter { $0.state.isActive }.count)) …"), role: .destructive) { confirmingStop = true }
                    .controlSize(.small).padding(.trailing, 8)   // apart from the buttons next to it
            }
            moreMenu(count: count, changedHere: changedHere, listed: rows)
            if store.observer {
                // Observer mode (Settings → Team): the deploy buttons are gone, and the script refuses anyway.
                Label(L("Observer", "Beobachter"), systemImage: "eye")
                    .foregroundStyle(.secondary).padding(.horizontal, 6)
                    .help(L("This Mac only looks. Turn it off in \(SettingsTab.team.path).", "Dieser Mac schaut nur zu. Abschalten unter \(SettingsTab.team.path)."))
            } else {
                Button {
                    // A second ⌘↩ while the first deploy is starting says so, instead of doing nothing.
                    if startingDeploy {
                        let t = L("A deploy is starting – one moment.", "Ein Deploy startet gerade – einen Moment.")
                        store.show(Store.Toast(text: t, ok: true))
                    } else { confirming = true }
                } label: {
                    if startingDeploy { ProgressView().controlSize(.small).accessibilityLabel(L("Deploy is starting", "Deploy startet")) }
                    Label(count > 0 && !nothingConnected ? L("Go live: \(count)", "\(count) live schalten") : Wording.goLive,
                          systemImage: "paperplane.fill").padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(count == 0 || nothingConnected)
                .help(nothingConnected ? Connection.footerHint : count == 0 ? L("Tick the projects first", "Zuerst Projekte anhaken")
                                 : goLiveSplit + "\n" + L("Puts the ticked projects live, after a confirmation (⌘↩)", "Schaltet die angehakten Projekte live, nach einer Rückfrage (⌘↩)"))
                .accessibilityHint(nothingConnected ? Connection.footerHint : count == 0 ? L("Tick the projects first", "Zuerst Projekte anhaken") : goLiveSplit)
            }
        }
        .padding(12)
        .onChange(of: count) { _, n in AccessibilityNotification.Announcement(n == 0 ? L("Nothing is ticked", "Nichts ist angehakt") : L("\(n) ticked", "\(n) angehakt")).post() }
        .background { savedSearchKeys }
        // ⌘A works with the menu closed too; the menu item shows the shortcut.
        .background {
            Button(L("Tick all changed", "Alle mit Änderungen anhaken")) { selectAllCommand() }
                .keyboardShortcut("a")
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            // ⌥⌘F: only failed projects, i.e. the search operator `is:failed` on or off.
            Button(L("Show failed only", "Nur Fehlgeschlagene zeigen")) { search = SearchQuery.toggledFailed(search) }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            // ⇧⌘C: the names of the ticked projects to the clipboard (IDEEN-19 10).
            Button(L("Copy the ticked names", "Angehakte Namen kopieren")) {
                if let t = TickedNames.text(selectedAll) {
                    copyAndSay(t, L("\(plural(selectedAll.count, "name", "names")) copied", "\(plural(selectedAll.count, "Name", "Namen")) kopiert"))
                } else { store.show(Store.Toast(text: L("Nothing is ticked", "Nichts ist angehakt"), ok: false)) }
            }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    private func moreMenu(count: Int, changedHere: Int, listed: ListRows) -> some View {
        Menu {
            // ⌘A belongs to the hidden button below the footer only: two items with one shortcut could
            // both fire. The title names the key instead.
            Button(waitsForFreshList ? L("Tick all changed (waits for the fresh list)", "Alle mit Änderungen anhaken (wartet auf die frische Liste)")
                                     : L("Tick all changed (⌘A)", "Alle mit Änderungen anhaken (⌘A)")) { selectAllCommand() }
                .disabled(changedHere == 0 || waitsForFreshList)
            // Ticks only; the deploy still needs its own click and confirmation.
            let fixed = listed.shown.filter { $0.releasable && $0.hasNewCommits && !$0.state.isActive && !$0.selected && isMerged(store.autofixState($0)) }
            if !fixed.isEmpty && !store.observer {
                Button(fixed.count == 1 ? L("Tick the merged fix", "Den gemergten Fix anhaken")
                       : L("Tick the \(fixed.count) merged fixes", "Die \(fixed.count) gemergten Fixes anhaken")) {
                    fixed.forEach { store.toggle($0.platform, $0.id) }
                }
            }
            // Every failed row shown, over all repos. Ticks only.
            let red = listed.shown.filter { $0.releasable && !$0.state.isActive && !$0.selected && Row.keyFigure($0) == .failed }
            if !red.isEmpty && !store.observer {
                Button(L("Tick the failed (\(red.count))", "Fehlgeschlagene anhaken (\(red.count))")) {
                    red.forEach { store.toggle($0.platform, $0.id) }
                }
            }
            if count > 0 {
                Button(L("Copy the ticked rows as a table", "Angehakte Zeilen als Tabelle kopieren")) {
                    copyAndSay(ListKeys.markdownTable(selectedAll, demo: Demo.on), L("Table copied", "Tabelle kopiert"))
                }
            }
            if count > 0 {
                Button(L("Clear the selection", "Auswahl leeren")) { scopes.forEach { store.clearSelection($0) } }
            }
            Button(Self.previewTitle(count: count, canPreview: !previewScopes.isEmpty)) {
                previewScopes.forEach { store.deploySelected($0, preview: true) }
            }
            .disabled(previewScopes.isEmpty || store.observer)
            let groupRepos = RepoGroup.groups(listed.visible).filter(\.showsHeader).compactMap(\.repo)
            if !groupRepos.isEmpty {
                if groupRepos.contains(where: { !collapsedRepos.contains($0) }) {
                    Button(L("Collapse all repo groups", "Alle Repo-Gruppen zuklappen")) {
                        collapsedReposRaw = collapsedRepos.union(groupRepos).sorted().joined(separator: "\n")
                    }
                }
                if groupRepos.contains(where: { collapsedRepos.contains($0) }) {
                    Button(L("Expand all repo groups", "Alle Repo-Gruppen aufklappen")) {
                        collapsedReposRaw = collapsedRepos.subtracting(groupRepos).sorted().joined(separator: "\n")
                    }
                }
            }
            let rows = listed.visible
            let waitingRows = rows.filter { $0.hasNewCommits }
            let errorRows = rows.filter { ListKeys.errorText($0) != nil }
            Menu(L("Copy", "Kopieren")) {
                Button(L("Copy list of waiting projects", "Liste der wartenden Projekte kopieren")) {
                    copyAndSay(DeployConfirm.waitingList(waitingRows), copiedText(waitingRows.count, ("project", "projects"), ("Projekt", "Projekte")))
                }
                .disabled(waitingRows.isEmpty)
                // The rows shown, as Markdown (IDEEN-20 9).
                Button(L("Copy the list as Markdown", "Liste als Markdown kopieren")) {
                    copyAndSay(ListMarkdown.text(rows), copiedText(rows.count, ("row", "rows"), ("Zeile", "Zeilen")))
                }
                .disabled(rows.isEmpty)
                Button(L("Copy a project table (repo, check path, owner)", "Projekttabelle kopieren (Repo, Prüfpfad, Verantwortliche)")) {
                    copyAndSay(ListMarkdown.table(rows, checkPath: { store.healthPath($0) }, owners: ListMarkdown.owners()),
                               copiedText(rows.count, ("row", "rows"), ("Zeile", "Zeilen")))
                }
                .disabled(rows.isEmpty)
                Button(L("Copy the list as CSV", "Liste als CSV kopieren")) {
                    copyAndSay(ListMarkdown.csv(rows), copiedText(rows.count, ("row", "rows"), ("Zeile", "Zeilen")))
                }
                .disabled(rows.isEmpty)
                Button(L("Copy as Markdown with pull request links", "Als Markdown mit Pull-Request-Links kopieren")) {
                    copyAndSay(ListMarkdown.textWithPRs(waitingRows), copiedText(waitingRows.count, ("project", "projects"), ("Projekt", "Projekte")))
                }
                .disabled(waitingRows.isEmpty)
                // Every error of the rows shown, for a ticket.
                Button(L("Copy all errors", "Alle Fehler kopieren")) {
                    copyAndSay(Self.errorList(errorRows), copiedText(errorRows.count, ("error", "errors"), ("Fehler", "Fehler")))
                }
                .disabled(errorRows.isEmpty)
            }
            Divider()
            Button(L("Deploy history …", "Deploy-Verlauf …")) { showJournal = true }
            Button(L("Latest messages …", "Letzte Meldungen …")) { showMessages = true }
                .disabled(store.messages.isEmpty)
            Button(L("Planned deploys …", "Geplante Deploys …")) { showPlanned = true }
            Toggle(L("Show the “AI windows” button", "Knopf „KI-Fenster“ zeigen"), isOn: Binding(get: { !hideAIButton }, set: { hideAIButton = !$0 }))
            // The Codex bug scan lives in Settings > Claude (CodexScan.swift): pick a repo there and run it.
            Button(L("Check with Codex …", "Mit Codex prüfen …")) { store.openSettings(.claude, anchor: "codex") }
        } label: {
            Text(Self.moreTitle(unread: store.unreadFailures))
                .foregroundStyle(store.unreadFailures > 0 ? Color.dangerText : Color.primary)
        }
        .fixedSize()
        .help(L("Tick all changed, preview deploy, deploy history, messages", "Alle mit Änderungen anhaken, Vorschau-Deploy, Deploy-Verlauf, Meldungen")
              + HeaderRules.failureList(store.messages, since: store.messagesSeenAt))
        .accessibilityLabel(L("More actions", "Weitere Aktionen"))
        .accessibilityValue(store.unreadFailures > 0 ? L("\(plural(store.unreadFailures, "unread failure", "unread failures"))", "\(plural(store.unreadFailures, "ungelesener Fehler", "ungelesene Fehler"))") : "")
        .onChange(of: showMessages) { _, on in if on { store.markMessagesSeen() } }
        .background { Color.clear.sheet(isPresented: $showPlanned) { PlannedDeploysSheet(observer: store.observer) } }
        .popover(isPresented: $showMessages) {
            MessagesPopover(store: store, item: messageItem, openLog: { showMessages = false; logItem = $0 }, close: { showMessages = false })
        }
    }

    /// "3 rows copied", for the copy menu.
    private func copiedText(_ n: Int, _ en: (String, String), _ de: (String, String)) -> String {
        L(plural(n, en.0, en.1) + " copied", plural(n, de.0, de.1) + " kopiert")
    }
}
