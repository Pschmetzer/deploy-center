// The project list, its empty state and the relative time.

import CoreSpotlight
import SwiftUI
import TipKit
import UniformTypeIdentifiers
import UserNotifications

/// Between the rows that are new since the last visit and the ones seen then. Not a row to pick.
private struct SeenDivider: View {
    var body: some View {
        HStack(spacing: 8) {
            line
            Text(L("Above: new since your last visit", "Darüber: neu seit deinem letzten Besuch"))
                .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).layoutPriority(1)
            line
        }
        .accessibilityElement(children: .combine)
        .selectionDisabled()
    }
    private var line: some View { Rectangle().fill(.quaternary).frame(height: 1).accessibilityHidden(true) }
}

struct ProjectList: View {
    @ObservedObject var store: PhoneStore
    @ObservedObject var asks: Asks
    @Binding var selection: String?
    @Binding var settings: Bool
    /// The group picked in the iPad's leading column; always "all" where there is none.
    @Binding var group: SidebarGroup
    /// Per window and kept when iPadOS restarts the app, like the selection (IDEEN-74 ui 1482).
    @SceneStorage("listQuery") private var query = ""
    @State private var clientFor: PhoneProject?
    /// The search, parsed once per change instead of once per project and pass (IDEEN-74 ui 105).
    @State private var search = ListSearch("")
    @SceneStorage("listScope") private var scope = Scope.all
    @State private var showAllLive = false
    @FocusState private var searchFocus: Bool
    @Environment(\.openURL) private var openURL
    static let collapseAbove = 15, collapseTo = 10
    /// What the search covers besides the text (the scope bar under the search field).
    enum Scope: String, Hashable {
        case all, waiting, building, failed, vercel, render
        /// One name for the button, the bar and VoiceOver.
        var title: String {
            switch self {
            case .all: return L("All", "Alle")
            case .waiting: return L("Waiting", "Wartend")
            case .building: return L("Building", "Baut")
            case .failed: return L("Failed", "Fehlgeschlagen")
            case .vercel: return "Vercel"
            case .render: return "Render"
            }
        }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var vSize
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Projects hidden until tomorrow on this iPhone (their keys and the end of the pause).
    @State private var hidden = Snooze.active()
    @State private var pins = Pins.all()
    /// The swipe tip's "Show me": this row slides aside for a moment.
    @State private var nudged: String?
    /// "Only changed": hides projects that are up to date.
    @AppStorage(RowDensity.defaultsKey) private var density = RowDensity.comfortable
    @AppStorage("groupByRepo") private var byRepo = false
    @State private var collapsedRepos = RepoGroups.collapsed()
    /// Long repository groups opened in full (ui 51).
    @State private var openRepos: Set<String> = []
    @AppStorage("onlyChanged") private var onlyChanged = false
    /// The swipes can be switched off in Settings: a swipe by accident does nothing then.
    @AppStorage("swipeOff") private var swipeOff = false
    @AppStorage(ListSort.defaultsKey) private var sort = ListSort.standard
    /// The "Up to date" section folded away (ui 53).
    @AppStorage("liveSectionCollapsed") private var liveCollapsed = false
    /// The number of auto-deploy projects when the hint was put away (ui 26).
    @AppStorage(AutoHint.defaultsKey) private var autoDismissed = -1
    /// The iPad's first pick was made (ui 131).
    @State private var preselected = false
    /// Reordering the pins (ui 38).
    @State private var editMode = EditMode.inactive
    /// When the list was seen before this visit; nil at the very first one.
    @State private var since = UserDefaults.standard.object(forKey: SinceVisit.defaultsKey) as? Date
    @State private var sheet: ListSheet?
    /// Picked in the selection sheet: the deploy question opens once the sheet is gone.
    @State private var picked: [PhoneProject]?
    @Environment(\.scenePhase) private var scenePhase
    private enum ListSheet: Identifiable {
        case select, today, tenMinutes, buildTime, hidden, pulls(String), previews(String)
        var id: String {
            switch self {
            case .select: "select"
            case .today: "today"
            case .tenMinutes: "tenMinutes"
            case .buildTime: "buildTime"
            case .hidden: "hidden"
            case .pulls(let k): "pulls/" + k
            case .previews(let k): "previews/" + k
            }
        }
    }
    /// "Hidden until tomorrow · Undo": the text and the hidden set before.
    @State private var toast: (text: String, undo: () -> Void)?
    @State private var loadStart = Date()
    @State private var loadSeconds: TimeInterval = 0

    var body: some View {
        // Also offline at the first start: nothing was ever read, and an empty list says nothing (IDEEN-12 C7).
        if store.projects.isEmpty && (store.loadedAt != nil || store.offline) {
            EmptyState(store: store, settings: $settings)
        } else {
            list
        }
    }

    private var list: some View {
        let firstRead = store.loading && store.projects.isEmpty
        // One pass over the projects for everything below (ui 17).
        let shown = store.projects.filter(matches)
        // A search shows hidden ones too.
        let visible = shown.filter { !(query.isEmpty && away($0)) }
        let pinned = Pins.inOrder(visible)
        let rest = visible.filter { !pins.contains($0.key) }
        var byGroup: [PhoneProject.Group: [PhoneProject]] = [:]
        let frozen = frozenKeys(visible)
        // "New since your last visit" on top of each section, with a line under it: only in the list's own order (a chosen
        // sort stays as chosen) and not while searching.
        var seenFrom: [PhoneProject.Group: String] = [:]
        if !byRepo {
            for g in PhoneProject.Group.allCases {
                let split = SinceVisit.divided(sort.sorted(rest.filter { $0.group == g }, frozen: frozen), since: sort == .standard && query.isEmpty ? since : nil)
                byGroup[g] = split.rows; seenFrom[g] = split.divider
            }
        }
        // Pinned ones stay in their group as a line pointing up, so the group counts all its projects (ui 133).
        let repos: [RepoGroups.Group] = byRepo ? RepoGroups.groups(sort.sorted(visible, frozen: frozen)) : []
        // "Same changes as …" on the order the screen shows, section by section (ui 103, 104).
        let sections: [[PhoneProject]] = [pinned] + PhoneProject.Group.allCases.compactMap { byGroup[$0] } + repos.map { $0.projects.filter { !pins.contains($0.key) } }
        let same = SameChanges.firstOf(sections: sections)
        let names = Dictionary(store.projects.map { ($0.key, $0.shownName) }, uniquingKeysWith: { a, _ in a })
        let sameNames = same.compactMapValues { names[$0] }
        return List(selection: $selection) {
            // No "all up to date" and zeros under the grey rows of the first read.
            // What the company's rules say about this phone now, and a freeze they set (IDEEN-74 E407, E420).
            PolicyBanner(store: store)
            if !firstRead {
                Section { top(shown) } footer: { footer }
            }
            if !pinned.isEmpty { pinnedSection(pinned, visible: visible, same: sameNames) }
            if byRepo {
                ForEach(repos, id: \.repo) { g in repoSection(g, same: sameNames) }
            }
            ForEach(byRepo ? [] : PhoneProject.Group.allCases, id: \.self) { g in groupSection(g, byGroup[g] ?? [], seenFrom: seenFrom[g], same: sameNames) }
            // A search or a picked number with no hit says so instead of an empty list.
            if !store.projects.isEmpty && visible.isEmpty { noHits }
            hiddenLine
            // Tips after the projects: on a small screen the first project stays above the fold (ui 16).
            Section { GuideCards(store: store, selection: $selection) }
        }
        .environment(\.editMode, $editMode)
        // iPhone landscape: no inset beside the notch, more text per row (ui 136).
        .modifier(PlainWhenShort(short: vSize == .compact))
        // The iPad opens the first failed, else the first waiting project beside the list, once (ui 131).
        .onChange(of: store.loadedAt, initial: true) { _, at in
            guard at != nil, !preselected, hSize == .regular, selection == nil else { return }
            preselected = true
            selection = ListPick.first(sort.sorted(store.projects.filter { !away($0) }))
        }
        // The window's name in the app switcher and Stage Manager says what waits (ui 135).
        .onChange(of: ListHeadline.line(store.projects), initial: true) { _, _ in
            let title = ListPick.windowTitle(waiting: store.waiting.count, failed: store.projects.filter(\.failed).count)
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { scene.title = title }
        }
        // VoiceOver hears when the first read is done (ui 146).
        .onChange(of: firstRead) { was, now in
            if was && !now && !store.projects.isEmpty {
                AccessibilityNotification.Announcement(plural(store.projects.count, ("project loaded", "Projekt geladen"), ("projects loaded", "Projekte geladen"))).post()
            }
        }
        // VoiceOver hears a failure that comes in while the list is open.
        .onChange(of: store.projects) { old, new in
            let added = ListNews.changes(old: old, new: new).failed
            if !added.isEmpty {
                AccessibilityNotification.Announcement(L("New failure: ", "Neuer Fehler: ") + added.map(\.shownName).joined(separator: ", ")).post()
            }
        }
        .onChange(of: store.offline) { _, off in
            AccessibilityNotification.Announcement(off ? L("Offline. Deploying is off.", "Offline. Deployen ist aus.") : L("Back online.", "Wieder online.")).post()
        }
        .onAppear { StartTimer.listShown(); hidden = Snooze.active(); pins = Pins.all(); search = ListSearch(query) }
        .onChange(of: query) { _, q in search = ListSearch(q) }
        // is:vulnerable reads the alerts first: only then, and again when the list was reloaded.
        .task(id: search.needsAlerts ? "\(store.projects.count) \(store.loadedAt?.timeIntervalSince1970 ?? 0)" : "") {
            if search.needsAlerts { await store.loadAlerts() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .nudgeFirstRow)) { _ in
            guard !reduceMotion, let key = store.projects.first(where: { hidden[$0.key] == nil })?.key else { return }
            withAnimation(.spring(duration: 0.35)) { nudged = key }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                withAnimation(.spring(duration: 0.35)) { nudged = nil }
            }
        }
        // A hidden project comes back on time while the list stays open (ui 64).
        .task(id: hidden) {
            guard let next = Snooze.nextEnd(hidden) else { return }
            try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow + 1)))
            if !Task.isCancelled { hidden = Snooze.active() }
        }
        .onReceive(NotificationCenter.default.publisher(for: SettingsFile.imported)) { _ in pins = Pins.all(); hidden = Snooze.active(); collapsedRepos = RepoGroups.collapsed() }
        // deploycenter://search?q=is:failed and "several projects have this name" fill the search (IDEEN-74 ui 1535, 1558).
        .onChange(of: store.searchRequest, initial: true) { _, q in if let q { query = q; scope = .all; searchFocus = q.isEmpty; store.searchRequest = nil } }
        // On the iPad the field stays in sight: no pull down to find it (ui 67).
        .searchable(text: $query, placement: hSize == .regular ? SearchFieldPlacement.navigationBarDrawer(displayMode: .always) : SearchFieldPlacement.automatic,
                    prompt: L("Name or is:failed", "Name oder is:failed"))
        // Four states only: with the two hosts the German words were cut on a small iPhone; the hosts are in the menu (ui 69).
        .searchScopes($scope) {
            Text(L("All", "Alle")).tag(Scope.all)
            Text(L("Waiting", "Wartet")).tag(Scope.waiting)
            Text(L("Building", "Baut")).tag(Scope.building)
            Text(L("Failed", "Fehlgeschlagen")).tag(Scope.failed)
        }
        .searchFocused($searchFocus)
        .searchSuggestions {
            ForEach(ListSearch.suggestions(for: query).filter { !ListSearch.unanswerable.contains($0) }, id: \.self) { s in
                // The term and what it finds (ui 72).
                VStack(alignment: .leading, spacing: 2) {
                    Text(s)
                    if let e = ListSearch.explain(s) { Text(e).font(.caption).foregroundStyle(.secondary) }
                }
                .searchCompletion(ListSearch.completing(query, with: s))
            }
            // Recent searches can hold real names: not while names are hidden.
            if query.isEmpty && !NameMask.on {
                ForEach(RecentSearches.all(), id: \.self) { r in Label(r, systemImage: "clock").searchCompletion(r) }
                if !RecentSearches.all().isEmpty { Button(L("Clear recent searches", "Letzte Suchen löschen")) { RecentSearches.clear() } }
            }
        }
        .onSubmit(of: .search) { remember() }
        // A search picked from the suggestions is remembered too, when the field is left (ui 76).
        .onChange(of: searchFocus) { _, focused in if !focused { remember() } }
        // ⌘1–6 and ⇧⌘P (Shortcuts.swift).
        .focusedSceneValue(\.listActions, ListActions(
            filter: { pick($0) }, pin: selected.map { p in { togglePin(p) } },
            search: { searchFocus = true }, toggleChanged: { onlyChanged.toggle() }, toggleGroups: { byRepo.toggle() },
            hide: selected.flatMap { p in hideable(p) ? { hide(p) } : nil },
            copy: selected.flatMap { p in p.shownDomain.map { d in { Clip.copy(d) } } },
            twoHosts: Set(store.projects.map(\.provider)).count > 1,
            current: ListShortcut.allCases.first { Self.scope(for: $0) == scope },
            pinned: selected.map { pins.contains($0.key) } ?? false,
            collapse: groupKey(open: true).map { r in { setGroup(r, open: false) } },
            expand: groupKey(open: false).map { r in { setGroup(r, open: true) } }))
        // Escape in the search: clear it and go back to the list.
        .onKeyPress(.escape) {
            guard searchFocus || !query.isEmpty else { return .ignored }
            query = ""; searchFocus = false; return .handled
        }
        // VoiceOver's rotor: from one failed project to the next.
        .accessibilityRotor(L("Failed projects", "Fehlgeschlagene Projekte"), entries: sort.sorted(shown.filter(\.failed)), entryLabel: \.shownName)
        .accessibilityRotor(L("Waiting projects", "Wartende Projekte"), entries: sort.sorted(shown.filter { $0.waits && hidden[$0.key] == nil }),
                            entryLabel: \.shownName)
        .accessibilityRotor(L("Pinned projects", "Angeheftete Projekte"), entries: Pins.inOrder(shown), entryLabel: \.shownName)
        .refreshable {
            await store.refreshByHand()
            // A pull with nothing new still says it worked.
            if Haptics.on { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            // Demo data is the same after a pull: said, so nobody waits for news (ui 137).
            AccessibilityNotification.Announcement(store.demo ? L("Demo data does not reload.", "Demodaten laden nicht neu.") : L("Updated", "Aktualisiert")).post()
        }
        .overlay(alignment: .top) { if firstRead { SkeletonRows(density: density, slow: SlowLoad.stage(seconds: loadSeconds), settings: { settings = true }) } }
        .overlay(alignment: .bottom) {
            if let t = toast {
                UndoToast(text: t.text) { t.undo(); toast = nil }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    // Cancelled by the next toast: that one stays (`try?` swallows the cancellation).
                    .task(id: t.text) { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { toast = nil } }
            }
        }
        .task(id: firstRead) {
            guard firstRead else { loadSeconds = 0; return }
            loadStart = Date()
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); loadSeconds = Date().timeIntervalSince(loadStart) }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { options(shown) }
        }
        .modifier(ClientLabelEditor(project: $clientFor, store: store))
        .sheet(item: $sheet, onDismiss: {
            hidden = Snooze.active(); pins = Pins.all()
            // One project gets its own question, with its summary and warnings.
            if let p = picked, let first = p.first { if p.count == 1 { asks.deploy = first } else { asks.deployAll = p } }
            picked = nil
        }) { s in
            // On the iPad a form-sized sheet keeps the list in sight; the Today card needs only half the iPhone (ui 100).
            switch s {
            case .select:
                SelectProjectsView(store: store, asks: asks, deploy: { picked = $0 }) { text, undo in toast = (text, undo) }
                    .presentationSizing(.form)
            case .today: TodayCardView(store: store).presentationDetents([.medium, .large]).presentationSizing(.form)
            // A deploy asks its own question once the sheet is gone, as for one picked project.
            case .tenMinutes: TenMinutesPhoneView(projects: visible, open: { selection = $0 }, deploy: { picked = [$0] }).presentationSizing(.form)
            case .buildTime: BuildTimeView(store: store) { selection = $0 }.presentationSizing(.form)
            case .hidden: HiddenProjectsView(store: store).presentationSizing(.form)
            // Straight from the row's menu, without opening the project first (ui 124).
            case .pulls(let k):
                if let p = store.projects.first(where: { $0.key == k }) { subpage { PullListView(store: store, project: p) } }
            case .previews(let k):
                if let p = store.projects.first(where: { $0.key == k }) { subpage { PreviewListView(store: store, project: p) } }
            }
        }
        .onChange(of: scenePhase) { old, phase in
            // Written when the app is left, read again when it comes back: opening a project is no new visit.
            if phase == .background && store.loadedAt != nil { UserDefaults.standard.set(Date(), forKey: SinceVisit.defaultsKey) }
            else if old == .background { since = UserDefaults.standard.object(forKey: SinceVisit.defaultsKey) as? Date }
        }
    }

    /// The waiting projects a freeze holds now (the MDM's, the Mac's or their repository's team file), worked out only
    /// while the list is sorted by what needs attention.
    private func frozenKeys(_ rows: [PhoneProject]) -> Set<String> {
        guard sort == .urgent else { return [] }
        let now = Date(), mdm = ManagedConfig.current.freezeCalendar ?? []
        var mac: Date?
        if !store.demo, !store.ignoreLink, let f = store.feed, f.closed(at: now) == true {
            mac = f.freeze?.changesAt.flatMap { ISO8601DateFormatter().date(from: $0) } ?? .distantFuture
        }
        return Set(rows.filter { p in
            p.waits && Freeze.active(Freeze.timeline(mdm: mdm, team: store.demo ? [] : store.cachedTeamFreezes(p), macUntil: mac, now: now).spans, now: now) != nil
        }.map(\.key))
    }

    // MARK: The first section

    @ViewBuilder private func top(_ shown: [PhoneProject]) -> some View {
        // Demo data is said at the top, not only in the small footer (ui 30).
        if store.demo {
            HStack {
                Label(L("Demo data · nothing is deployed", "Demodaten · nichts wird deployt"), systemImage: "theatermasks").foregroundStyle(Color.activeText)
                Spacer()
                Button(L("End", "Beenden")) { store.demo = false }.buttonStyle(.borderless).accessibilityLabel(L("End demo", "Demo beenden"))
            }
            .font(.footnote.weight(.semibold))
        }
        // The most important state first: a refused key, not a small line under all projects.
        if store.keyRefused {
            Button { settings = true } label: {
                Label(L("A key was refused. Check the keys in Settings.", "Ein Schlüssel wurde abgelehnt. Schlüssel in den Einstellungen prüfen."), systemImage: "key.slash")
                    .foregroundStyle(Color.warningText)
            }
        }
        // The first error is seen at the top too; the footer under 200 rows is far away (ui 32).
        if let first = store.errors.first {
            DisclosureGroup {
                ForEach(Array(store.errors.enumerated()), id: \.offset) { errorLine($0.element) }
            } label: {
                Label(first, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Color.errorText).lineLimit(2)
            }
        }
        if store.offline {
            HStack {
                Label(L("Offline\(store.loadedAt.map { " (read " + relative($0) + ")" } ?? ""). Deploying and rolling back are off.",
                        "Offline\(store.loadedAt.map { " (Stand " + relative($0) + ")" } ?? ""). Deployen und Zurückrollen sind aus."),
                      systemImage: "wifi.slash").font(.footnote).foregroundStyle(Color.warningText)
                Spacer()
                Button(L("Check again", "Erneut prüfen")) { Task { await store.reload() } }.font(.footnote).buttonStyle(.borderless)
            }
        }
        if let s = since, let news = SinceVisit.line(store.projects, since: s) {
            HStack {
                // A tap on the news shows what failed.
                Button { query = "is:failed" } label: { Label(news, systemImage: "sparkles").font(.footnote) }.buttonStyle(.plain)
                Spacer()
                Button { dismissNews() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(L("Dismiss", "Ausblenden"))
            }
            // VoiceOver: one element, dismissing is an action.
            .accessibilityElement(children: .ignore).accessibilityLabel(news)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { query = "is:failed" }
            .accessibilityAction(named: L("Dismiss", "Ausblenden")) { dismissNews() }
        }
        // In iPhone landscape the numbers in one row say the same as the headline: the room goes to the list (ui 12).
        if !(vSize == .compact && AdaptiveLayout.summary(AdaptiveLayout.TextScale(typeSize)) == .row) {
            // The first heading of the screen looks like one (ui 134).
            let feed = store.demo ? DemoData.feed() : (store.ignoreLink ? nil : store.feed)
            let headline = ListHeadline.line(store.projects, today: ListHeadline.today(feed), stale: store.stale)
            // A long press takes the sentence along, for a chat or a ticket.
            Text(headline).font(.headline).accessibilityAddTraits(.isHeader)
                .contextMenu { Button { copy(headline) } label: { Label(L("Copy", "Kopieren"), systemImage: "doc.on.doc") } }
                .accessibilityAction(named: L("Copy", "Kopieren")) { copy(headline) }
            if UserDefaults.standard.bool(forKey: "costLine"), let usd = store.weekCost {
                Text(L("Builds 7 days: \(CostLogic.money(usd, currency: feed?.costs?.currency))", "Builds 7 Tage: \(CostLogic.money(usd, currency: feed?.costs?.currency))"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        // Hidden projects are not counted; the PR number has a filter of its own (IDEEN-74 ui 170, 171, 187).
        Summary(store: store, active: scope, hidden: Set(store.projects.filter(away).map(\.key)), prsActive: query == "is:pr",
                onPRs: { query = query == "is:pr" ? "" : "is:pr" }) { scope = scope == $0 ? .all : $0 }
        if onlyChanged {
            Button { onlyChanged = false } label: { Label(L("Only changed projects are shown · Show all", "Nur geänderte Projekte sichtbar · Alle zeigen"), systemImage: "line.3.horizontal.decrease.circle.fill") }
        }
        if search.needsAlerts && !store.demo, let note = SupplyChain.alertsNote(repos: Set(store.projects.compactMap(\.repo)), read: store.alertsByRepo.mapValues({ $0.counts })) {
            Label(note, systemImage: "shield.lefthalf.filled").font(.footnote).foregroundStyle(.secondary)
        }
        // A filter picked on a number is visible and undone here: the scope bar shows only while searching.
        if scope != .all {
            Button { scope = .all } label: { Label(L("Filter: \(scope.title) · Show all", "Filter: \(scope.title) · Alle zeigen"), systemImage: "line.3.horizontal.decrease.circle.fill") }
        }
        Group {
            PhoneHealthCard(store: store, showFailed: { query = "is:failed" }) { key in
                if let p = store.projects.first(where: { $0.key == key }) { hide(p, for: .hour) }
            }
            FeedCard(store: store)
            OpenIncidentsRow(store: store)
            ClientOverview(store: store, query: $query)
            ClientLockRow(store: store, search: search)
            WallModeOffer()
            ObserverLine()
            AutopilotCard(store: store) { query = "is:pr" }
        }
        deployAll(shown)
        let auto = store.projects.filter(\.autoDeploy).count
        if AutoHint.shows(count: auto, dismissed: autoDismissed) {
            HStack {
                // The point of the app: these build on every push, and every build costs. A tap shows them (ui 23).
                Button { query = "is:auto" } label: {
                    Label(auto == 1 ? L("1 project builds on every push (auto-deploy or Git connected).", "1 Projekt baut bei jedem Push (Auto-Deploy oder Git verbunden).")
                                    : L("\(auto) projects build on every push (auto-deploy or Git connected).", "\(auto) Projekte bauen bei jedem Push (Auto-Deploy oder Git verbunden)."),
                          systemImage: "bolt.fill")
                        .font(.footnote).foregroundStyle(Color.warningText)
                }
                .buttonStyle(.plain)
                Spacer()
                // Put away until the number changes (ui 26).
                Button { withAnimation(reduceMotion ? nil : .default) { autoDismissed = auto } } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(L("Dismiss", "Ausblenden"))
            }
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: L("Show these projects", "Diese Projekte zeigen")) { query = "is:auto" }
            .accessibilityAction(named: L("Dismiss", "Ausblenden")) { autoDismissed = auto }
        }
    }

    /// "Deploy all 3 waiting …", or the one waiting project by name (ui 22); only what the list shows now.
    @ViewBuilder private func deployAll(_ shown: [PhoneProject]) -> some View {
        let waitingShown = shown.filter { $0.group == .waiting && hidden[$0.key] == nil }
        let ready = waitingShown.filter { asks.canDeploy($0, store) }
        if ready.count >= 2 || (store.offline && waitingShown.count >= 2) {
            Button { asks.deployAll = ready } label: {
                Label(DeployAllLabel.text(store.offline ? waitingShown.count : ready.count, host: scope == .vercel ? "Vercel" : scope == .render ? "Render" : nil), systemImage: "paperplane.fill")
            }
            .prominentRow().disabled(ready.count < 2)
            if store.offline { Text(L("Off while offline", "Aus, solange offline")).font(.footnote).foregroundStyle(.secondary) }
        } else if ready.count == 1, let one = ready.first {
            Button { asks.deploy = one } label: { Label(DeployAllLabel.one(one.shownName), systemImage: "paperplane.fill") }
                .prominentRow()
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let at = store.loadedAt {
                // Read again every half minute, so "a minute ago" does not stay "now"; once it is an hour old, every minute is enough (ui 29).
                TimelineView(.periodic(from: .now, by: Freshness.level(at) == .veryOld ? 60 : 30)) { _ in
                    let level = Freshness.level(at)
                    // A tap reads again: a second way besides the pull, also for Switch Control (ui 27); "(old)" is not told by colour alone (ui 28).
                    Button { Task { await store.refreshByHand() } } label: {
                        Text((store.offline ? L("Offline · ", "Offline · ") : "")
                             + (store.demo ? L("Demo data · ", "Demodaten · ") : "") + L("Updated ", "Stand ") + relative(at) + Freshness.note(level))
                            .foregroundStyle(level == .veryOld ? Color.warningText : Color.secondary)
                    }
                    .buttonStyle(.plain).disabled(store.loading)
                    .accessibilityHint(L("Reads again", "Liest neu"))
                }
            } else if store.offline {
                Text(L("Offline", "Offline"))
            }
            // Lists can be incomplete without an error: GitHub leaves out organisations the token is not authorised for.
            if case .partial(let ids) = KeyHealth.sso, !ids.isEmpty {
                Text(L("\(ids.count) organisation(s) hidden: authorise the token for their SAML SSO.",
                       "\(ids.count) Organisation(en) ausgeblendet: das Token für deren SAML-SSO autorisieren.")).foregroundStyle(Color.warningText)
            } else if case .required(let url?) = KeyHealth.sso {
                Link(L("Authorise the GitHub token for SAML SSO", "GitHub-Token für SAML-SSO autorisieren"), destination: url)
            }
            if store.loading && !store.projects.isEmpty { ProgressView().controlSize(.small).accessibilityLabel(L("Reading", "Lese")) }
            // By position: two notes with the same wording are two rows, not one id twice.
            ForEach(Array(store.errors.enumerated()), id: \.offset) { errorLine($0.element) }
            if !store.stale.isEmpty {
                Label(L("Could not read just now, showing the last state: ", "Gerade nicht lesbar, zeige den letzten Stand: ") + store.stale.map(\.rawValue).sorted().joined(separator: ", "),
                      systemImage: "clock.badge.exclamationmark")
            }
        }
    }

    /// An error with a way to copy it into a ticket and to try again (ui 31).
    @ViewBuilder private func errorLine(_ text: String) -> some View {
        Text(text).foregroundStyle(Color.errorText)
            .accessibilityLabel(L("Error: \(text)", "Fehler: \(text)"))    // the red alone says nothing to VoiceOver
            .contextMenu {
                Button { Clip.copy(text, log: true) } label: { Label(L("Copy", "Kopieren"), systemImage: "doc.on.doc") }
                Button { Task { await store.refreshByHand() } } label: { Label(L("Try again", "Erneut versuchen"), systemImage: "arrow.clockwise") }
            }
            .accessibilityAction(named: L("Copy", "Kopieren")) { Clip.copy(text, log: true) }
        ErrorHelpLink(message: text)
    }

    /// Put away and remembered at once: after a crash or a quit from the switcher the old news does not come back (ui 102).
    private func dismissNews() {
        withAnimation(reduceMotion ? nil : .default) { since = nil }
        if store.loadedAt != nil { UserDefaults.standard.set(Date(), forKey: SinceVisit.defaultsKey) }
    }

    // MARK: Sections

    private func pinnedSection(_ pinned: [PhoneProject], visible: [PhoneProject], same: [String: String]) -> some View {
        let behind = pins.filter { k in store.projects.contains { $0.key == k } && !visible.contains { $0.key == k } }.count
        return Section {
            // In the person's own order; "Reorder" moves them (ui 38).
            ForEach(pinned) { row($0, same: same) }
                .onMove { from, to in
                    Pins.move(shown: pinned.map(\.key), from: from, to: to)
                    pins = Pins.all()
                }
        } header: {
            HStack {
                Text(L("Pinned (\(pinned.count))", "Angeheftet (\(pinned.count))")
                     + (behind > 0 ? L(" · \(behind) hidden by the filter", " · \(behind) durch Filter verborgen") : ""))
                Spacer()
                if pinned.count >= 2 {
                    Button(editMode.isEditing ? L("Done", "Fertig") : L("Reorder", "Ordnen")) {
                        withAnimation(reduceMotion ? nil : .default) { editMode = editMode.isEditing ? .inactive : .active }
                    }
                    .font(.footnote).buttonStyle(.borderless)
                }
            }
        }
    }

    private func repoSection(_ g: RepoGroups.Group, same: [String: String]) -> some View {
        let open = !collapsedRepos.contains(g.repo)
        let cut = LongGroup.cut(g.projects.count, open: openRepos.contains(g.repo), searching: !query.isEmpty)
        let rows = cut.map { Array(g.projects.prefix($0)) } ?? g.projects
        return Section {
            if open {
                ForEach(rows) { p in
                    if pins.contains(p.key) {
                        Label(L("\(p.shownName) (pinned above)", "\(p.shownName) (oben angeheftet)"), systemImage: "pin")
                            .font(.footnote).foregroundStyle(.secondary).selectionDisabled()
                    } else {
                        row(p, same: same)
                    }
                }
                // As long as the "Up to date" section: cut to its first rows until asked for (ui 51).
                if cut != nil {
                    Button(L("Show \(g.projects.count - rows.count) more", "\(g.projects.count - rows.count) weitere zeigen")) { openRepos.insert(g.repo) }
                } else if openRepos.contains(g.repo) && query.isEmpty {
                    Button(L("Show fewer", "Weniger zeigen")) { openRepos.remove(g.repo) }
                }
            }
        } header: {
            Button { setGroup(g.repo, open: !open) } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(g.repo == RepoGroups.noRepo ? L("No repository", "Kein Repository") : (NameMask.on ? NameMask.repoAlias(g.repo) : g.repo)).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                        Text(g.line).font(.caption)
                    }
                    Spacer()
                    // A collapsed group does not hide a failure (ui 46).
                    if !open && g.failed > 0 {
                        Label("\(g.failed)", systemImage: "xmark.octagon.fill").font(.caption.weight(.semibold)).foregroundStyle(Color.errorText)
                            .accessibilityHidden(true)
                    }
                    Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain).accessibilityHint(open ? L("Collapses the group", "Klappt die Gruppe zu") : L("Expands the group", "Klappt die Gruppe auf"))
            .accessibilityValue(open ? L("expanded", "aufgeklappt") : L("collapsed", "zugeklappt")).accessibilityAddTraits(.isHeader)
            // A monorepo's waiting projects in one question (ui 47); it asks first, as always.
            .contextMenu {
                let ready = g.projects.filter { $0.group == .waiting && hidden[$0.key] == nil && asks.canDeploy($0, store) }
                if ready.count == 1, let one = ready.first {
                    Button { asks.deploy = one } label: { Label(DeployAllLabel.one(one.shownName), systemImage: "paperplane") }
                } else if ready.count > 1 {
                    Button { asks.deployAll = ready } label: { Label(L("Deploy waiting in this repo …", "Wartende dieses Repos deployen …"), systemImage: "paperplane") }
                }
                Button { setGroup(g.repo, open: !open) } label: {
                    Label(open ? L("Collapse", "Zuklappen") : L("Expand", "Aufklappen"), systemImage: open ? "chevron.up" : "chevron.down")
                }
            }
        }
    }

    @ViewBuilder private func groupSection(_ g: PhoneProject.Group, _ all: [PhoneProject], seenFrom: String?, same: [String: String]) -> some View {
        // A long "Up to date" list is cut to its first rows until asked for (IDEEN-12 C52); a search shows everything it finds.
        let cut = g == .live && all.count > Self.collapseAbove && !showAllLive && query.isEmpty
        let rows = cut ? Array(all.prefix(Self.collapseTo)) : all
        // "Up to date" folds away with a tap on its header (ui 53); a search opens it.
        let folded = g == .live && liveCollapsed && query.isEmpty
        if !rows.isEmpty {
            Section {
                if !folded {
                    ForEach(rows) { p in
                        if p.key == seenFrom { SeenDivider() }
                        row(p, same: same)
                    }
                    if cut {
                        let more = all.count - rows.count
                        Button(L("Show \(more) more", "\(more) weitere zeigen")) { showAllLive = true }
                    } else if g == .live && showAllLive && all.count > Self.collapseAbove && query.isEmpty {
                        Button(L("Show fewer", "Weniger zeigen")) { showAllLive = false }
                    }
                }
            } header: {
                if g == .live {
                    Button { withAnimation(reduceMotion ? nil : .default) { liveCollapsed.toggle() } } label: {
                        HStack {
                            Text("\(g.title) (\(all.count))")
                            Spacer()
                            Image(systemName: "chevron.right").rotationEffect(.degrees(folded ? 0 : 90)).accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(folded ? L("collapsed", "zugeklappt") : L("expanded", "aufgeklappt")).accessibilityAddTraits(.isHeader)
                } else {
                    Text("\(g.title) (\(all.count))")
                }
            }
        }
    }

    @ViewBuilder private var noHits: some View {
        if group != .all && !store.projects.contains(where: inGroup) {
            ContentUnavailableView {
                Label(L("No project in this group", "Kein Projekt in dieser Gruppe"), systemImage: "folder")
            } actions: {
                Button(L("Show all projects", "Alle Projekte zeigen")) { group = .all }
            }
        } else if store.projects.contains(where: matches) && query.isEmpty {
            Text(L("All matching projects are hidden.", "Alle passenden Projekte sind ausgeblendet.")).foregroundStyle(.secondary)
        } else if query.isEmpty {
            // The same look as the empty search (ui 55).
            ContentUnavailableView {
                Label(onlyChanged && scope == .all ? L("Nothing has changed", "Nichts hat sich geändert") : L("No match", "Kein Treffer"),
                      systemImage: onlyChanged && scope == .all ? "checkmark.circle" : "line.3.horizontal.decrease.circle")
            } description: {
                Text(onlyChanged && scope == .all ? store.projects.unreadNote(store.stale) ?? L("Everything is up to date.", "Alles ist aktuell.")
                                                  : L("No project matches this filter right now.", "Zu diesem Filter passt gerade kein Projekt."))
            } actions: {
                Button { scope = .all; onlyChanged = false } label: { Label(L("Reset filter", "Filter zurücksetzen"), systemImage: "line.3.horizontal.decrease.circle") }
            }
        } else {
            ContentUnavailableView {
                Label(L("No results", "Keine Treffer"), systemImage: "magnifyingglass")
            } description: {
                // A typo in a term, or repo: while names are hidden, is said (ui 59).
                Text(L("Nothing matches ", "Nichts passt zu ") + QueryDescription.text(search) + "."
                     + (QueryDescription.hint(search, masked: NameMask.on).map { "\n" + $0 } ?? "")
                     + (search.missingData.map { "\n" + $0 } ?? ""))
            } actions: {
                Button(L("Clear search", "Suche löschen")) { query = "" }
                if scope != .all { Button(L("Search all projects", "In allen Projekten suchen")) { scope = .all } }
                // The examples are buttons: the syntax is learnt by tapping (ui 60).
                ForEach(["is:failed", "is:waiting", "platform:render"], id: \.self) { term in
                    Button(L("Try \(term)", "\(term) versuchen")) { query = term }.font(.footnote)
                }
            }
        }
    }

    @ViewBuilder private var hiddenLine: some View {
        let awayRows = store.projects.filter(away)
        if !awayRows.isEmpty {
            Section {
                Button(awayRows.count == 1 ? L("Show 1 hidden project", "1 ausgeblendetes Projekt zeigen") : L("Show \(awayRows.count) hidden projects", "\(awayRows.count) ausgeblendete Projekte zeigen")) { sheet = .hidden }
                    .font(.footnote)
                // The same projects as the button counts (ui 63).
                if let sum = Snooze.summary(hidden, only: Set(awayRows.map(\.key))) { Text(sum).font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }

    // MARK: Menu

    private func options(_ shown: [PhoneProject]) -> some View {
        Menu {
            Picker(L("Sort: \(sort.title)", "Sortierung: \(sort.title)"), selection: $sort) {
                ForEach(ListSort.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Section(L("View", "Ansicht")) {
                Picker(L("Row detail", "Zeilendetails"), selection: $density) {
                    ForEach(RowDensity.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle(L("Hide up-to-date projects", "Aktuelle Projekte ausblenden"), isOn: $onlyChanged)
                Toggle(isOn: $byRepo) {
                    Text(L("Group by repository", "Nach Repository gruppieren"))
                    // Hidden names make the group names stand-ins too (ui 92).
                    if NameMask.on { Text(L("Repositories show as stand-ins", "Repositories erscheinen als Platzhalter")) }
                }
            }
            // The hosts are here, not in the scope bar (ui 69).
            if Set(store.projects.map(\.provider)).count > 1 {
                Picker(L("Platform", "Plattform"), selection: Binding(get: { scope == .vercel || scope == .render ? scope : .all }, set: { scope = $0 })) {
                    Text(L("All platforms", "Alle Plattformen")).tag(Scope.all)
                    Text("Vercel").tag(Scope.vercel)
                    Text("Render").tag(Scope.render)
                }
                .pickerStyle(.menu)
            }
            if byRepo {
                // Groups with a failed project stay open; only the sensible one of the two is offered.
                let calm = RepoGroups.groups(store.projects).filter { g in !g.projects.contains { $0.failed } }.map(\.repo)
                if !calm.allSatisfy({ collapsedRepos.contains($0) }) {
                    Button(L("Collapse all groups", "Alle Gruppen zuklappen")) {
                        UserDefaults.standard.set(calm, forKey: RepoGroups.collapsedKey); collapsedRepos = RepoGroups.collapsed()
                    }
                }
                if !collapsedRepos.isEmpty {
                    Button(L("Expand all groups", "Alle Gruppen aufklappen")) {
                        UserDefaults.standard.removeObject(forKey: RepoGroups.collapsedKey); collapsedRepos = []
                    }
                }
            }
            Divider()
            Section(L("Tools", "Werkzeuge")) {
                Button { sheet = .select } label: { Label(L("Select projects …", "Projekte auswählen …"), systemImage: "checklist") }
                Button { sheet = .today } label: { Label(L("Today card …", "Heute-Karte …"), systemImage: "rectangle.on.rectangle") }
                Button { sheet = .tenMinutes } label: { Label(L("I have 10 minutes …", "Ich habe 10 Minuten …"), systemImage: "timer") }
                let vercelKey = store.demo || store.token(.vercel) != nil
                Button { sheet = .buildTime } label: { Label(L("Build time …", "Build-Zeit …") + (vercelKey ? "" : L(" (Vercel only)", " (nur Vercel)")), systemImage: "gauge.with.needle") }
                    .disabled(!vercelKey)
            }
            // One entry for the three ways to share (ui 86).
            Menu {
                ShareLink(item: store.shareText) { Label(L("Status summary", "Statusübersicht"), systemImage: "text.alignleft") }.managedShare()
                ShareLink(item: ListMarkdown.text(store.projects)) { Label(L("List as Markdown", "Liste als Markdown"), systemImage: "text.badge.checkmark") }.managedShare()
                ShareLink(item: ListMarkdown.text(shown)) { Label(L("Visible as Markdown", "Sichtbare als Markdown"), systemImage: "text.badge.checkmark") }.managedShare()
            } label: { Label(L("Share", "Teilen"), systemImage: "square.and.arrow.up") }
        } label: {
            Label(L("List options", "Listenoptionen"), systemImage: sort == .standard ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
        }
    }

    // MARK: Helpers

    private var selected: PhoneProject? { store.projects.first { $0.key == selection } }
    private static func scope(for s: ListShortcut) -> Scope {
        switch s {
        case .all: .all
        case .waiting: .waiting
        case .building: .building
        case .failed: .failed
        case .vercel: .vercel
        case .render: .render
        }
    }
    private func pick(_ s: ListShortcut) {
        scope = Self.scope(for: s)
        // The scope bar is hidden without a search: say what the key did.
        let n = store.projects.filter(matches).count
        AccessibilityNotification.Announcement(L("Filter: \(scope.title), \(n) projects", "Filter: \(scope.title), \(n) Projekte")).post()
    }

    /// Kept as a recent search when it finds something (names stay out while hidden).
    private func remember() {
        guard !query.isEmpty, store.projects.contains(where: matches) else { return }
        RecentSearches.add(query, masked: NameMask.on)
    }

    /// The repository of the selected project when its group can go that way (⌘← / ⌘→, ui 48).
    private func groupKey(open: Bool) -> String? {
        guard byRepo, let p = selected else { return nil }
        let r = p.repo ?? RepoGroups.noRepo
        return collapsedRepos.contains(r) != open ? r : nil
    }
    private func setGroup(_ repo: String, open: Bool) {
        guard collapsedRepos.contains(repo) == open else { return }
        withAnimation(reduceMotion ? nil : .default) { RepoGroups.toggle(repo); collapsedRepos = RepoGroups.collapsed() }
    }

    /// Hides until tomorrow and offers the way back.
    private func hide(_ p: PhoneProject, for length: SnoozeLength = .tomorrow) {
        let before = hidden
        Snooze.hide(p.key, for: length); hidden = Snooze.active()
        withAnimation(reduceMotion ? nil : .default) {
            toast = (ListToast.hidden(p.shownName, length), { Snooze.restore(before); hidden = Snooze.active() })
        }
    }

    /// One row with its menu, swipes and VoiceOver actions: the same in "Pinned" and in its group.
    private func row(_ p: PhoneProject, same: [String: String]) -> some View {
        Row(p: p, running: store.running[p.key], sameAs: same[p.key], stale: store.stale.contains(p.provider),
            hiddenUntil: hidden[p.key], density: density, showHost: store.mixedHosts,
            canDeploy: asks.canDeploy(p, store), canRollBack: asks.canRollBack(p, store), pinned: pins.contains(p.key),
            approvals: store.gateLocks[p.key].flatMap { $0.lock != nil && $0.need > 0 ? "\($0.have.count)/\($0.need)" : nil },
            risk: risk(of: p), hasNote: !ProjectNotes.get(p.key).isEmpty, autofixing: autofixing(p))
            .offset(x: nudged == p.key ? -44 : 0).tag(p.key)
            .contextMenu { menu(p) } preview: { ProjectPeek(p: p) }
            .swipeActions(edge: .leading) {
                if !swipeOff {
                    Button { swipeUsed(); togglePin(p) } label: { Label(pinTitle(p), systemImage: pins.contains(p.key) ? "pin.slash" : "pin") }
                        .tint(Color.warningText)
                    if hideable(p) {
                        Button { swipeUsed(); hide(p) } label: { Label(L("Hide", "Ausblenden"), systemImage: "moon.zzz") }
                            .tint(.gray)
                    }
                    // Swipe to the right: the domain, after the pin so a full swipe keeps pinning.
                    if let d = p.shownDomain, let url = DetailStatus.domainURL(d) {
                        Button { swipeUsed(); openURL(url) } label: { Label(L("Open domain", "Domain öffnen"), systemImage: "safari") }
                            .tint(.accentColor)
                    }
                }
            }
            .hoverEffect(.highlight)
            .modifier(ProjectDrag(p: p))
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if !swipeOff && asks.canDeploy(p, store) {
                    Button { swipeUsed(); asks.deploy = p } label: { Label(L("Deploy", "Deployen"), systemImage: "paperplane") }
                        .tint(.accentColor)
                        // Voice Control: "Tap Deploy Atlas" as well as "Tap Deploy".
                        .accessibilityInputLabels([L("Deploy \(p.shownName)", "\(p.shownName) deployen"), L("Deploy", "Deployen")])
                }
            }
            // VoiceOver: the same actions as the detail view, without opening it.
            .accessibilityActions {
                Button(pinTitle(p)) { togglePin(p) }
                if asks.canDeploy(p, store) { Button(L("Deploy …", "Deployen …")) { asks.deploy = p } }
                if asks.canRollBack(p, store) { Button(L("Roll back …", "Zurückrollen …")) { asks.askRollback(p, store) } }
                if let d = p.shownDomain, let url = DetailStatus.domainURL(d) {
                    Button(L("Open domain", "Domain öffnen")) { openURL(url) }
                }
                if hideable(p) { Button(L("Hide until tomorrow morning", "Bis morgen früh ausblenden")) { hide(p) } }
                if let s = p.liveSha { Button(L("Copy live SHA", "Live-SHA kopieren")) { copy(s) } }
                if let url = p.dashboardURL { Button(L("Open in dashboard", "Im Dashboard öffnen")) { openURL(url) } }
            }
    }

    /// The Mac's rating of what waits, as the detail shows it (iPhone link); "red" or "yellow".
    private func risk(of p: PhoneProject) -> String? {
        guard p.changed, !store.demo, !store.ignoreLink, let s = store.autopilot else { return nil }
        return DetailStatus.risk(risks: s.autopilot.risks, key: DetailStatus.riskKey(provider: p.provider, name: p.name, id: p.id), noteAt: s.at, staleAfter: AutopilotCard.staleAfter)?.level
    }

    /// The Mac's autofix is on this failed build (iPhone link).
    private func autofixing(_ p: PhoneProject) -> Bool {
        guard p.failed, !store.demo, !store.ignoreLink, let s = store.autopilot else { return false }
        return DetailStatus.autofixing(s.autopilot.autofixing, key: DetailStatus.riskKey(provider: p.provider, name: p.name, id: p.id), noteAt: s.at, staleAfter: AutopilotCard.staleAfter)
    }

    /// Waiting and failed projects can be hidden for a while; a failed old test branch need not shout all day (ui 125).
    private func hideable(_ p: PhoneProject) -> Bool { p.group == .waiting || p.failed }
    /// Hidden on this iPhone and not shown unless a search finds it.
    private func away(_ p: PhoneProject) -> Bool { hideable(p) && hidden[p.key] != nil }

    /// Copied, and said so: a tick to feel and to hear (ui 127).
    private func copy(_ text: String) {
        Clip.copy(text, log: true)
        if Haptics.on { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        AccessibilityNotification.Announcement(L("Copied", "Kopiert")).post()
    }

    /// A page of the detail in a sheet of its own, with a way out.
    private func subpage<Page: View>(@ViewBuilder _ page: () -> Page) -> some View {
        NavigationStack {
            page().toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { sheet = nil } } }
        }
        .presentationSizing(.form)
    }

    private func pinTitle(_ p: PhoneProject) -> String { pins.contains(p.key) ? L("Unpin", "Nicht mehr anheften") : L("Pin to top", "Oben anheften") }
    private func togglePin(_ p: PhoneProject) {
        withAnimation(reduceMotion ? nil : .default) { Pins.toggle(p.key); pins = Pins.all() }
        if Haptics.on { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        AccessibilityNotification.Announcement(pins.contains(p.key) ? L("Pinned", "Angeheftet") : L("Unpinned", "Nicht mehr angeheftet")).post()
    }

    /// The first swipe or menu action retires its tip: no tip about what is already known.
    private func swipeUsed() { SwipeTip().invalidate(reason: .actionPerformed) }
    private func menuUsed() { MenuTip().invalidate(reason: .actionPerformed) }

    @ViewBuilder private func menu(_ p: PhoneProject) -> some View {
        Section {
            Button { menuUsed(); asks.deploy = p } label: { Label(L("Deploy …", "Deployen …"), systemImage: "paperplane") }
                .disabled(!asks.canDeploy(p, store))
                .accessibilityInputLabels([L("Deploy \(p.shownName)", "\(p.shownName) deployen"), L("Deploy", "Deployen")])
            Button(role: .destructive) { menuUsed(); asks.askRollback(p, store) } label: { Label(L("Roll back …", "Zurückrollen …"), systemImage: "arrow.uturn.backward") }
                .disabled(!asks.canRollBack(p, store))
                .accessibilityInputLabels([L("Roll back", "Zurückrollen")])
            // Greyed out is no answer: say why.
            if !asks.canDeploy(p, store) {
                Text(p.deployBlocked(running: store.running[p.key] != nil, offline: store.offline) ?? L("Nothing to deploy right now.", "Gerade gibt es nichts zu deployen."))
            }
            if !asks.canRollBack(p, store) {
                Text(HistoryRows.goBackBlock(offline: store.offline, paused: p.paused, building: p.building, working: store.running[p.key] != nil, neverDeployed: p.neverDeployed)
                     ?? L("Rolling back is not possible right now.", "Zurückrollen geht gerade nicht."))
            }
        }
        if let d = p.shownDomain, let url = DetailStatus.domainURL(d) {
            Button { menuUsed(); openURL(url) } label: { Label(L("Open domain", "Domain öffnen"), systemImage: "safari") }
            Button { menuUsed(); Clip.copy(d) } label: { Label(L("Copy domain", "Domain kopieren"), systemImage: "doc.on.doc") }
        }
        Button { menuUsed(); clientFor = p } label: { Label(L("Client …", "Kunde …"), systemImage: "building.2") }
        ShareLink(item: p.statusLine) { Label(L("Share status", "Status teilen"), systemImage: "square.and.arrow.up") }.managedShare()
        Button { menuUsed(); togglePin(p) } label: { Label(pinTitle(p), systemImage: pins.contains(p.key) ? "pin.slash" : "pin") }
        if hideable(p) {
            Menu {
                ForEach(SnoozeLength.allCases, id: \.self) { l in
                    Button(l.title) { menuUsed(); hide(p, for: l) }
                }
            } label: { Label(L("Hide …", "Ausblenden …"), systemImage: "moon.zzz") }
        }
        if let s = p.liveSha {
            Button { menuUsed(); copy(s) } label: { Label(L("Copy live SHA", "Live-SHA kopieren"), systemImage: "doc.on.doc") }
            // Seven letters, as people paste them into a chat (ui 129).
            Button { menuUsed(); copy(ListPick.shortSha(s)) } label: { Label(L("Copy short SHA", "Kurze SHA kopieren"), systemImage: "number") }
        }
        // The project's pages that are a level down in its detail, straight from here (ui 124).
        if p.repo != nil && p.branch != nil {
            Button { menuUsed(); sheet = .pulls(p.key) } label: { Label(L("Pull requests …", "Pull Requests …"), systemImage: "arrow.triangle.pull") }
        }
        if p.provider == .vercel {
            Button { menuUsed(); sheet = .previews(p.key) } label: { Label(L("Previews …", "Vorschauen …"), systemImage: "eye.square") }
        }
        if let url = p.dashboardURL {
            Button { menuUsed(); openURL(url) } label: { Label(p.provider == .vercel ? L("Open in Vercel", "In Vercel öffnen") : L("Open in Render", "In Render öffnen"), systemImage: "arrow.up.forward.app") }
        }
    }

    private func inGroup(_ p: PhoneProject) -> Bool { group.contains(p, pinned: pins.contains(p.key), running: store.running[p.key] != nil) }

    private func matches(_ p: PhoneProject) -> Bool {
        if !inGroup(p) { return false }
        switch scope {
        case .all: break
        case .waiting: if !p.waits { return false }
        case .building: if !p.building && store.running[p.key] == nil { return false }
        case .failed: if !p.failed { return false }
        case .vercel: if p.provider != .vercel { return false }
        case .render: if p.provider != .render { return false }
        }
        if onlyChanged && p.group == .live && !pins.contains(p.key) { return false }
        let client = search.clients.isEmpty && search.notClients.isEmpty ? nil : store.client(p, labels: Tenants.labels())
        if store.clientLocked(client, search) { return false }
        return search.isEmpty || search.matches(p, pinned: pins.contains(p.key), approval: store.approvalStatus(p),
                                                center: CostLogic.center(p.name, in: store.feed?.costs?.centers), client: client, alerts: store.alerts(of: p))
    }
}


/// A row can be dragged as text into Notes or Mail beside the app (iPad): the name (the stand-in while names are hidden)
/// and the address. Not where the organization turned sharing off.
private struct ProjectDrag: ViewModifier {
    let p: PhoneProject
    func body(content: Content) -> some View {
        if ManagedConfig.current.refusal(.share) == nil { content.draggable([p.shownName, p.shownDomain.flatMap(DetailStatus.domainURL)?.absoluteString].compactMap { $0 }.joined(separator: "\n")) } else { content }
    }
}

/// A plain list where the height is short (iPhone landscape); the system's style everywhere else (ui 136).
private struct PlainWhenShort: ViewModifier {
    let short: Bool
    func body(content: Content) -> some View {
        if short { content.listStyle(.plain) } else { content }
    }
}
