// The project list, its empty state and the relative time.

import CoreSpotlight
import SwiftUI
import TipKit
import UniformTypeIdentifiers
import UserNotifications

struct ProjectList: View {
    @ObservedObject var store: PhoneStore
    @ObservedObject var asks: Asks
    @Binding var selection: String?
    @Binding var settings: Bool
    @State private var query = ""
    @State private var scope = Scope.all
    @State private var showAllLive = false
    @FocusState private var searchFocus: Bool
    @Environment(\.openURL) private var openURL
    static let collapseAbove = 15, collapseTo = 10
    /// What the search covers besides the text (the scope bar under the search field).
    enum Scope: Hashable {
        case all, waiting, building, failed, vercel, render
        /// One name for the button, the bar and VoiceOver.
        var title: String {
            switch self {
            case .all: return L("All", "Alle")
            case .waiting: return L("Waiting", "Wartend")
            case .building: return L("Building", "Baut")
            case .failed: return L("Failed", "Fehler")
            case .vercel: return "Vercel"
            case .render: return "Render"
            }
        }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Projects hidden until tomorrow on this iPhone (their keys and the end of the pause).
    @State private var hidden = Snooze.active()
    @State private var pins = Pins.all()
    /// The swipe tip's "Show me": this row slides aside for a moment.
    @State private var nudged: String?
    /// "Only changed": hides projects that are up to date.
    @AppStorage(RowDensity.defaultsKey) private var density = RowDensity.comfortable
    @AppStorage("groupByRepo") private var byRepo = false
    @State private var collapsedRepos = RepoGroups.collapsed()
    @AppStorage("onlyChanged") private var onlyChanged = false
    @AppStorage(ListSort.defaultsKey) private var sort = ListSort.standard
    /// When the list was seen before this visit; nil at the very first one.
    @State private var since = UserDefaults.standard.object(forKey: SinceVisit.defaultsKey) as? Date
    @State private var sheet: ListSheet?
    /// Picked in the selection sheet: the deploy question opens once the sheet is gone.
    @State private var picked: [PhoneProject]?
    @Environment(\.scenePhase) private var scenePhase
    private enum ListSheet: String, Identifiable { case select, today, buildTime, hidden; var id: String { rawValue } }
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
        return List(selection: $selection) {
            // No "all up to date" and zeros under the grey rows of the first read.
            if !firstRead { Section {
                // The most important state first: a refused key, not a small line under all projects.
                if store.keyRefused {
                    Button { settings = true } label: {
                        Label(L("A key was refused. Check the keys in Settings.", "Ein Schlüssel wurde abgelehnt. Schlüssel in den Einstellungen prüfen."), systemImage: "key.slash")
                            .foregroundStyle(Color.warningText)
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
                        Button { withAnimation(reduceMotion ? nil : .default) { since = nil } } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(L("Dismiss", "Ausblenden"))
                    }
                    // VoiceOver: one element, dismissing is an action.
                    .accessibilityElement(children: .ignore).accessibilityLabel(news)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { query = "is:failed" }
                    .accessibilityAction(named: L("Dismiss", "Ausblenden")) { since = nil }
                }
                Text(ListHeadline.line(store.projects)).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Summary(store: store, active: scope) { scope = scope == $0 ? .all : $0 }
                    .accessibilityElement(children: .contain).accessibilityLabel(L("Summary", "Übersicht"))
                if onlyChanged {
                    Button { onlyChanged = false } label: { Label(L("Only changed projects are shown · Show all", "Nur geänderte Projekte sichtbar · Alle zeigen"), systemImage: "line.3.horizontal.decrease.circle.fill") }
                }
                // A filter picked on a number is visible and undone here: the scope bar shows only while searching.
                if scope != .all {
                    Button { scope = .all } label: { Label(L("Filter: \(scope.title) · Show all", "Filter: \(scope.title) · Alle zeigen"), systemImage: "line.3.horizontal.decrease.circle.fill") }
                }
                PhoneHealthCard(store: store, showFailed: { query = "is:failed" }) { key in
                    if let p = store.projects.first(where: { $0.key == key }) { hide(p, for: .hour) }
                }
                FeedCard(store: store)
                GuideCards(store: store, selection: $selection)
                AutopilotCard(store: store) { query = "is:pr" }
                // Only what the list shows now (scope and search), and the host named when one is picked.
                let waitingShown = store.projects.filter { $0.group == .waiting && hidden[$0.key] == nil && matches($0) }
                let ready = waitingShown.filter { asks.canDeploy($0, store) }
                if ready.count >= 2 || (store.offline && waitingShown.count >= 2) {
                    Button { asks.deployAll = ready } label: {
                        Label(DeployAllLabel.text(store.offline ? waitingShown.count : ready.count, host: scope == .vercel ? "Vercel" : scope == .render ? "Render" : nil), systemImage: "paperplane.fill")
                    }
                    .buttonStyle(.borderedProminent).disabled(ready.count < 2)
                    if store.offline { Text(L("Off while offline", "Aus, solange offline")).font(.footnote).foregroundStyle(.secondary) }
                }
                let auto = store.projects.filter(\.autoDeploy).count
                if auto > 0 {
                    // The point of the app: these build on every push, and every build costs.
                    Label(auto == 1 ? L("1 project builds on every push (auto-deploy or Git connected).", "1 Projekt baut bei jedem Push (Auto-Deploy oder Git verbunden).")
                                    : L("\(auto) projects build on every push (auto-deploy or Git connected).", "\(auto) Projekte bauen bei jedem Push (Auto-Deploy oder Git verbunden)."),
                          systemImage: "bolt.fill")
                        .font(.footnote).foregroundStyle(Color.warningText)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let at = store.loadedAt {
                        // Read again every half minute, so "a minute ago" does not stay "now".
                        TimelineView(.periodic(from: .now, by: 30)) { _ in
                            Text((store.offline ? L("Offline · ", "Offline · ") : "")
                                 + (store.demo ? L("Demo data · ", "Demodaten · ") : "") + L("Updated ", "Stand ") + relative(at))
                                .foregroundStyle(Freshness.level(at) == .veryOld ? Color.warningText : Color.secondary)
                        }
                    } else if store.offline {
                        Text(L("Offline", "Offline"))
                    }
                    if store.loading && !store.projects.isEmpty { ProgressView().controlSize(.small).accessibilityLabel(L("Reading", "Lese")) }
                    // By position: two notes with the same wording are two rows, not one id twice.
                    ForEach(Array(store.errors.enumerated()), id: \.offset) { Text($0.element).foregroundStyle(Color.errorText) }
                    if !store.stale.isEmpty {
                        Text(L("Could not read just now, showing the last state: ", "Gerade nicht lesbar, zeige den letzten Stand: ") + store.stale.map(\.rawValue).sorted().joined(separator: ", "))
                    }
                }
            } }
            // A search shows hidden ones too.
            let visible = store.projects.filter { matches($0) && !($0.group == .waiting && query.isEmpty && hidden[$0.key] != nil) }
            let pinned = sort.sorted(visible.filter { pins.contains($0.key) })
            if !pinned.isEmpty {
                let behind = pins.filter { k in store.projects.contains { $0.key == k } && !visible.contains { $0.key == k } }.count
                Section { ForEach(pinned) { row($0) } } header: {
                    Text(L("Pinned (\(pinned.count))", "Angeheftet (\(pinned.count))")
                         + (behind > 0 ? L(" · \(behind) hidden by the filter", " · \(behind) durch Filter verborgen") : ""))
                }
            }
            if byRepo {
                ForEach(RepoGroups.groups(sort.sorted(visible.filter { !pins.contains($0.key) })), id: \.repo) { g in
                    let open = !collapsedRepos.contains(g.repo)
                    Section {
                        if open { ForEach(g.projects) { row($0) } }
                    } header: {
                        Button { withAnimation(reduceMotion ? nil : .default) { RepoGroups.toggle(g.repo); collapsedRepos = RepoGroups.collapsed() } } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(g.repo == RepoGroups.noRepo ? L("No repository", "Kein Repository") : (NameMask.on ? NameMask.alias(g.repo) : g.repo)).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                                    Text(g.line).font(.caption)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(.plain).accessibilityHint(open ? L("Collapses the group", "Klappt die Gruppe zu") : L("Expands the group", "Klappt die Gruppe auf"))
                        .accessibilityValue(open ? L("expanded", "aufgeklappt") : L("collapsed", "zugeklappt")).accessibilityAddTraits(.isHeader)
                    }
                }
            }
            ForEach(byRepo ? [] : PhoneProject.Group.allCases, id: \.self) { g in
                let all = sort.sorted(visible.filter { $0.group == g && !pins.contains($0.key) })
                // A long "Up to date" list is cut to its first rows until asked for (IDEEN-12 C52); a search shows everything it finds.
                let cut = g == .live && all.count > Self.collapseAbove && !showAllLive && query.isEmpty
                let rows = cut ? Array(all.prefix(Self.collapseTo)) : all
                if !rows.isEmpty {
                    Section {
                        ForEach(rows) { row($0) }
                        if cut {
                            let more = all.count - rows.count
                            Button(L("Show \(more) more", "\(more) weitere zeigen")) { showAllLive = true }
                        } else if g == .live && showAllLive && all.count > Self.collapseAbove && query.isEmpty {
                            Button(L("Show fewer", "Weniger zeigen")) { showAllLive = false }
                        }
                    } header: { Text("\(g.title) (\(all.count))") }
                }
            }
            // A search or a picked number with no hit says so instead of an empty list.
            if !store.projects.isEmpty && visible.isEmpty {
                if store.projects.contains(where: matches) && query.isEmpty {
                    Text(L("All matching projects are hidden.", "Alle passenden Projekte sind ausgeblendet.")).foregroundStyle(.secondary)
                } else if query.isEmpty {
                    Text(onlyChanged && scope == .all ? L("Nothing has changed. Everything is up to date.", "Nichts hat sich geändert. Alles ist aktuell.")
                                                      : L("No project matches this filter right now.", "Zu diesem Filter passt gerade kein Projekt."))
                        .foregroundStyle(.secondary)
                    Button { scope = .all; onlyChanged = false } label: { Label(L("Reset filter", "Filter zurücksetzen"), systemImage: "line.3.horizontal.decrease.circle") }.buttonStyle(.borderless)
                } else {
                    ContentUnavailableView {
                        Label(L("No results", "Keine Treffer"), systemImage: "magnifyingglass")
                    } description: {
                        Text(L("Nothing matches ", "Nichts passt zu ") + QueryDescription.text(ListSearch(query))
                               + L(". Try is:failed, platform:render or repo:name.", ". Versuche is:failed, platform:render oder repo:name."))
                    } actions: {
                        Button(L("Clear search", "Suche löschen")) { query = "" }
                        if scope != .all { Button(L("Search all projects", "In allen Projekten suchen")) { scope = .all } }
                    }
                }
            }
            let away = store.projects.filter { $0.group == .waiting && hidden[$0.key] != nil }.count
            if away > 0 {
                Button(away == 1 ? L("Show 1 hidden project", "1 ausgeblendetes Projekt zeigen") : L("Show \(away) hidden projects", "\(away) ausgeblendete Projekte zeigen")) { sheet = .hidden }
                    .font(.footnote)
                if let sum = Snooze.summary(hidden) { Text(sum).font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .onChange(of: store.offline) { _, off in
            AccessibilityNotification.Announcement(off ? L("Offline. Deploying is off.", "Offline. Deployen ist aus.") : L("Back online.", "Wieder online.")).post()
        }
        .onAppear { StartTimer.listShown(); hidden = Snooze.active(); pins = Pins.all() }
        .onReceive(NotificationCenter.default.publisher(for: .nudgeFirstRow)) { _ in
            guard !reduceMotion, let key = store.projects.first(where: { hidden[$0.key] == nil })?.key else { return }
            withAnimation(.spring(duration: 0.35)) { nudged = key }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                withAnimation(.spring(duration: 0.35)) { nudged = nil }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: SettingsFile.imported)) { _ in pins = Pins.all(); hidden = Snooze.active(); collapsedRepos = RepoGroups.collapsed() }
        .searchable(text: $query, prompt: L("Name or is:failed", "Name oder is:failed"))
        .searchScopes($scope) {
            Text(L("All", "Alle")).tag(Scope.all)
            Text(L("Waiting", "Wartet")).tag(Scope.waiting)
            Text(L("Building", "Baut")).tag(Scope.building)
            Text(L("Failed", "Fehler")).tag(Scope.failed)
            // The host scopes only when there are two hosts to tell apart.
            if Set(store.projects.map(\.provider)).count > 1 {
                Text("Vercel").tag(Scope.vercel)
                Text("Render").tag(Scope.render)
            }
        }
        .searchFocused($searchFocus)
        .searchSuggestions {
            ForEach(ListSearch.suggestions(for: query), id: \.self) { s in
                Text(s).searchCompletion(ListSearch.completing(query, with: s))
            }
            // Recent searches can hold real names: not while names are hidden.
            if query.isEmpty && !NameMask.on {
                ForEach(RecentSearches.all(), id: \.self) { r in Label(r, systemImage: "clock").searchCompletion(r) }
                if !RecentSearches.all().isEmpty { Button(L("Clear recent searches", "Letzte Suchen löschen")) { RecentSearches.clear() } }
            }
        }
        .onSubmit(of: .search) { if store.projects.contains(where: matches) { RecentSearches.add(query) } }
        // ⌘1–6 and ⇧⌘P (Shortcuts.swift).
        .focusedSceneValue(\.listActions, ListActions(
            filter: { pick($0) }, pin: selected.map { p in { togglePin(p) } },
            search: { searchFocus = true }, toggleChanged: { onlyChanged.toggle() }, toggleGroups: { byRepo.toggle() },
            hide: selected.flatMap { p in p.group == .waiting ? { hide(p) } : nil },
            copy: selected.flatMap { p in p.shownDomain.map { d in { UIPasteboard.general.string = d } } },
            twoHosts: Set(store.projects.map(\.provider)).count > 1,
            current: ListShortcut.allCases.first { Self.scope(for: $0) == scope },
            pinned: selected.map { pins.contains($0.key) } ?? false))
        // Escape in the search: clear it and go back to the list.
        .onKeyPress(.escape) {
            guard searchFocus || !query.isEmpty else { return .ignored }
            query = ""; searchFocus = false; return .handled
        }
        // VoiceOver's rotor: from one failed project to the next.
        .accessibilityRotor(L("Failed projects", "Fehlgeschlagene Projekte"), entries: sort.sorted(store.projects.filter { $0.failed && matches($0) }),
                            entryLabel: \.shownName)
        .accessibilityRotor(L("Waiting projects", "Wartende Projekte"), entries: sort.sorted(store.projects.filter { $0.group == .waiting && hidden[$0.key] == nil && matches($0) }),
                            entryLabel: \.shownName)
        .accessibilityRotor(L("Pinned projects", "Angeheftete Projekte"), entries: sort.sorted(store.projects.filter { pins.contains($0.key) && matches($0) }),
                            entryLabel: \.shownName)
        .refreshable {
            await store.refreshByHand()
            // A pull with nothing new still says it worked.
            if Haptics.on { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            AccessibilityNotification.Announcement(L("Updated", "Aktualisiert")).post()
        }
        .overlay(alignment: .top) { if firstRead { SkeletonRows(density: density, slow: SlowLoad.stage(seconds: loadSeconds), settings: { settings = true }) } }
        .overlay(alignment: .bottom) {
            if let t = toast {
                UndoToast(text: t.text) { t.undo(); toast = nil }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: t.text) { try? await Task.sleep(for: .seconds(6)); toast = nil }
            }
        }
        .task(id: firstRead) {
            guard firstRead else { loadSeconds = 0; return }
            loadStart = Date()
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); loadSeconds = Date().timeIntervalSince(loadStart) }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                ShareLink(item: store.shareText) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel(L("Share status summary", "Statusübersicht teilen"))
            }
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Picker(L("Sort: \(sort.title)", "Sortierung: \(sort.title)"), selection: $sort) {
                        ForEach(ListSort.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Section(L("View", "Ansicht")) {
                    Picker(L("Row detail", "Zeilendetails"), selection: $density) {
                        ForEach(RowDensity.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Toggle(L("Hide up-to-date projects", "Aktuelle Projekte ausblenden"), isOn: $onlyChanged)
                    Toggle(L("Group by repository", "Nach Repository gruppieren"), isOn: $byRepo)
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
                    ShareLink(item: ListMarkdown.text(store.projects)) { Label(L("Share list as Markdown", "Liste als Markdown teilen"), systemImage: "text.badge.checkmark") }
                    ShareLink(item: ListMarkdown.text(store.projects.filter(matches))) { Label(L("Share visible as Markdown", "Sichtbare als Markdown teilen"), systemImage: "text.badge.checkmark") }
                    Divider()
                    Section(L("Tools", "Werkzeuge")) {
                    Button { sheet = .select } label: { Label(L("Select projects …", "Projekte auswählen …"), systemImage: "checklist") }
                    Button { sheet = .today } label: { Label(L("Today card …", "Heute-Karte …"), systemImage: "rectangle.on.rectangle") }
                    let vercelKey = store.demo || store.token(.vercel) != nil
                    Button { sheet = .buildTime } label: { Label(L("Build time …", "Build-Zeit …") + (vercelKey ? "" : L(" (Vercel only)", " (nur Vercel)")), systemImage: "gauge.with.needle") }
                        .disabled(!vercelKey)
                    }
                } label: { Image(systemName: sort == .standard ? "ellipsis.circle" : "ellipsis.circle.fill") }
                .accessibilityLabel(L("List options", "Listenoptionen"))
            }
        }
        .sheet(item: $sheet, onDismiss: {
            hidden = Snooze.active(); pins = Pins.all()
            // One project gets its own question, with its summary and warnings.
            if let p = picked, let first = p.first { if p.count == 1 { asks.deploy = first } else { asks.deployAll = p } }
            picked = nil
        }) { s in
            switch s {
            case .select:
                SelectProjectsView(store: store, asks: asks, deploy: { picked = $0 }) { text, undo in toast = (text, undo) }
            case .today: TodayCardView(store: store)
            case .buildTime: BuildTimeView(store: store) { selection = $0 }
            case .hidden: HiddenProjectsView(store: store)
            }
        }
        .onChange(of: scenePhase) { old, phase in
            // Written when the app is left, read again when it comes back: opening a project is no new visit.
            if phase == .background && store.loadedAt != nil { UserDefaults.standard.set(Date(), forKey: SinceVisit.defaultsKey) }
            else if old == .background { since = UserDefaults.standard.object(forKey: SinceVisit.defaultsKey) as? Date }
        }
    }

    private var sameAsAbove: Set<String> { SameChanges.repeated(store.projects.filter { $0.group == .waiting }) }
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

    /// Hides until tomorrow and offers the way back.
    private func hide(_ p: PhoneProject, for length: SnoozeLength = .tomorrow) {
        let before = hidden
        Snooze.hide(p.key, for: length); hidden = Snooze.active()
        withAnimation(reduceMotion ? nil : .default) {
            toast = (ListToast.hidden(p.shownName, length), { Snooze.restore(before); hidden = Snooze.active() })
        }
    }

    /// One row with its menu, swipes and VoiceOver actions: the same in "Pinned" and in its group.
    private func row(_ p: PhoneProject) -> some View {
        Row(p: p, running: store.running[p.key], same: sameAsAbove.contains(p.key), density: density)
            .offset(x: nudged == p.key ? -44 : 0).tag(p.key)
            .contextMenu { menu(p) }
            .swipeActions(edge: .leading) {
                Button { swipeUsed(); togglePin(p) } label: { Label(pinTitle(p), systemImage: pins.contains(p.key) ? "pin.slash" : "pin") }
                    .tint(Color.warningText)
                if p.group == .waiting {
                    Button { swipeUsed(); hide(p) } label: { Label(L("Hide", "Ausblenden"), systemImage: "moon.zzz") }
                        .tint(.gray)
                }
            }
            .hoverEffect(.highlight)
            .modifier(DomainDrag(domain: p.shownDomain))
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if asks.canDeploy(p, store) {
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
                if let d = p.shownDomain, let url = URL(string: "https://" + d) {
                    Button(L("Open domain", "Domain öffnen")) { openURL(url) }
                }
                if p.group == .waiting { Button(L("Hide until tomorrow morning", "Bis morgen früh ausblenden")) { hide(p) } }
                if let s = p.liveSha { Button(L("Copy live SHA", "Live-SHA kopieren")) { UIPasteboard.general.string = s } }
                if let url = p.dashboardURL { Button(L("Open in dashboard", "Im Dashboard öffnen")) { openURL(url) } }
            }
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
                Text(store.offline ? L("Offline: deploying is off.", "Offline: Deployen ist aus.") : p.building ? L("A build is running.", "Ein Build läuft.") : L("Nothing to deploy right now.", "Gerade gibt es nichts zu deployen."))
            }
            if !asks.canRollBack(p, store) { Text(store.offline ? L("Offline: rolling back is off.", "Offline: Zurückrollen ist aus.") : L("No earlier deploy known.", "Kein früherer Deploy bekannt.")) }
        }
        if let d = p.shownDomain, let url = URL(string: "https://" + d) {
            Button { menuUsed(); openURL(url) } label: { Label(L("Open domain", "Domain öffnen"), systemImage: "safari") }
            Button { menuUsed(); UIPasteboard.general.string = d } label: { Label(L("Copy domain", "Domain kopieren"), systemImage: "doc.on.doc") }
        }
        Button { menuUsed(); togglePin(p) } label: { Label(pinTitle(p), systemImage: pins.contains(p.key) ? "pin.slash" : "pin") }
        if p.group == .waiting {
            Menu {
                ForEach(SnoozeLength.allCases, id: \.self) { l in
                    Button(l.title) { menuUsed(); hide(p, for: l) }
                }
            } label: { Label(L("Hide …", "Ausblenden …"), systemImage: "moon.zzz") }
        }
        if let s = p.liveSha {
            Button { menuUsed(); UIPasteboard.general.string = s } label: { Label(L("Copy live SHA", "Live-SHA kopieren"), systemImage: "doc.on.doc") }
        }
        if let url = p.dashboardURL {
            Button { menuUsed(); openURL(url) } label: { Label(p.provider == .vercel ? L("Open in Vercel", "In Vercel öffnen") : L("Open in Render", "In Render öffnen"), systemImage: "arrow.up.forward.app") }
        }
    }

    private func matches(_ p: PhoneProject) -> Bool {
        switch scope {
        case .all: break
        case .waiting: if p.group != .waiting { return false }
        case .building: if !p.building && store.running[p.key] == nil { return false }
        case .failed: if !p.failed { return false }
        case .vercel: if p.provider != .vercel { return false }
        case .render: if p.provider != .render { return false }
        }
        if onlyChanged && p.group == .live && !pins.contains(p.key) { return false }
        let q = ListSearch(query)
        return q.isEmpty || q.matches(p, pinned: pins.contains(p.key))
    }
}

/// Grey placeholder rows while the first read is under way (instead of a lone spinner).
struct SkeletonRows: View {
    var density = RowDensity.comfortable
    var slow = SlowLoad.normal
    var settings: () -> Void = {}
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(0..<6, id: \.self) { _ in
                    HStack(spacing: 12) {
                        Image(systemName: "circle.fill").font(.title3)
                        // The detailed row has a second mark (status and avatar).
                        if density == .comfortable { Image(systemName: "circle.fill").font(.title3) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Project name placeholder", "Platzhalter für den Projektnamen")).font(.body.weight(.semibold))
                            Text(L("waiting · Vercel", "wartet · Vercel")).font(.caption)
                        }
                    }
                }
            }
            .redacted(reason: .placeholder)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Loading projects", "Projekte werden geladen"))
            if slow >= .slow {
                Text(L("Still loading – the connection seems slow.", "Lädt noch – die Verbindung scheint langsam.")).font(.footnote).foregroundStyle(.secondary)
            }
            if slow == .stuck { Button(L("Open settings", "Einstellungen öffnen"), action: settings).buttonStyle(.bordered) }
        }
        .padding(.horizontal)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Keys are set, but nothing came back: why, and what to do.
struct EmptyState: View {
    @ObservedObject var store: PhoneStore
    @Binding var settings: Bool
    var body: some View {
        // In a scroll view, so the pull to reload works here too.
        ScrollView {
            content.containerRelativeFrame(.vertical)
        }
        .refreshable { await store.refreshByHand() }
    }
    private var content: some View {
        ContentUnavailableView {
            if store.offline && store.loadedAt == nil {
                Label(L("You are offline", "Du bist offline"), systemImage: "wifi.slash")
            } else if store.errors.isEmpty {
                Label(L("No projects found", "Keine Projekte gefunden"), systemImage: "tray")
            } else {
                Label(L("Could not read your projects", "Deine Projekte konnten nicht gelesen werden"), systemImage: "exclamationmark.triangle")
            }
        } description: {
            if store.offline && store.loadedAt == nil {
                Text(L("Deploy Center needs a connection to read your projects. They load when you are back online.",
                       "Deploy Center braucht Internet, um deine Projekte zu lesen. Sie laden, sobald du wieder online bist."))
            } else if store.errors.isEmpty {
                Text(L("The keys work, but these accounts show no projects or services. For a Vercel team, enter its team ID in Settings. For Render, check that the key comes from the account that owns the services.",
                       "Die Schlüssel funktionieren, aber diese Konten zeigen keine Projekte oder Dienste. Für ein Vercel-Team trage seine Team-ID in den Einstellungen ein. Bei Render prüfe, ob der Schlüssel von dem Konto stammt, dem die Dienste gehören."))
            } else {
                Text(store.errors.joined(separator: "\n"))
            }
        } actions: {
            Button { Task { await store.reload() } } label: {
                if store.loading { ProgressView() } else { Text(L("Try again", "Erneut versuchen")) }
            }
            .buttonStyle(.borderedProminent).disabled(store.loading)
            Button(L("Settings", "Einstellungen")) { settings = true }
        }
    }
}

/// "5 minutes ago" in the app's language.
func relative(_ d: Date) -> String {
    d.formatted(Date.RelativeFormatStyle(presentation: .named, locale: appLocale))
}

/// A row can be dragged as the project's address into Notes or Mail beside the app (iPad); nothing without a domain.
private struct DomainDrag: ViewModifier {
    let domain: String?
    func body(content: Content) -> some View {
        if let d = domain, let url = URL(string: "https://" + d) { content.draggable(url) } else { content }
    }
}
