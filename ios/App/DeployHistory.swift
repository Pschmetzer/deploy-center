// Recent deploys of a project (the build log is in BuildLogView.swift, its commit row and hint card in LogCards.swift,
// the words and numbers of this list in HistoryRows.swift).

import Charts
import SwiftUI

/// The last deploys of one project: state, time, commit; a built one can go live again.
struct DeployHistoryView: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    /// Opens the deploy question; nil where this view cannot ask (the recent deploys' sheet) or a deploy is off.
    var deploy: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    /// iPad with a keyboard: the row the arrows marked, and the log Return opened.
    @State private var selected: String?
    @State private var opened: String?
    @State private var records: [DeployRecord]?
    @State private var approvals: [AuditLog.Row] = []
    /// When the list was read: coming back from a log within a minute reads nothing again (IDEEN-74 689).
    @State private var loadedAt: Date?
    @State private var rollbacks: [Date] = []
    @State private var freezes: [Freeze.Span] = []
    @State private var again: DeployRecord?
    /// Filter and period per project, kept for the window (IDEEN-74 681).
    @SceneStorage private var filterRaw: String
    @SceneStorage private var spanDays: Int
    @State private var query = ""
    @SceneStorage("historyStatsOpen") private var statsOpen = true
    /// The list could not be read: that is not "no deploys yet".
    @State private var loadFailed = false
    /// Why it failed, in the app's words (offline, 401, 429).
    @State private var why: String?
    @State private var loading = false
    /// The newest read: a pull to refresh during the first load must not be overwritten by the slower answer.
    @State private var generation = 0
    /// How many deploys are asked for; "Load more" adds 15 up to 60.
    @State private var limit = 15
    /// The deploy that just went live again, marked for a moment.
    @State private var highlight: String?
    @State private var infoOpen: String?
    @FocusState private var searchFocus: Bool

    init(store: PhoneStore, project: PhoneProject, deploy: (() -> Void)? = nil) {
        _store = ObservedObject(wrappedValue: store)
        self.project = project
        self.deploy = deploy
        _filterRaw = SceneStorage(wrappedValue: HistoryFilter.all.rawValue, "historyFilter." + project.key)
        _spanDays = SceneStorage(wrappedValue: 0, "historySpan." + project.key)
    }

    private var filter: HistoryFilter { HistoryFilter(rawValue: filterRaw) ?? .all }
    private var since: Date? { spanDays > 0 ? Date().addingTimeInterval(-Double(spanDays) * 86_400) : nil }
    /// What the list shows: filter, period and search, the same rows the export takes (IDEEN-74 684).
    private func visible(_ records: [DeployRecord]) -> [DeployRecord] {
        HistoryInsight.search(filter.apply(records, since: since), query)
    }

    /// Why "Make live again" is off for this project now; nil when it is offered. As the detail's "Roll back".
    private func block(_ p: PhoneProject) -> String? {
        HistoryRows.goBackBlock(offline: store.offline, paused: p.paused, building: p.building, working: store.running[project.key] != nil,
                                neverDeployed: p.neverDeployed)
    }

    var body: some View {
        // The project as listed now, found once per drawing (the one passed in is from when the view opened).
        let current = store.projects.first { $0.key == project.key } ?? project
        let blocked = block(current)
        let typical = BuildTime.typical(records ?? [])
        return List(selection: width == .regular ? $selected : .constant(nil)) {
            if let records {
                if records.isEmpty && loadFailed {
                    ContentUnavailableView {
                        Label(L("The history could not be loaded.", "Der Verlauf konnte nicht geladen werden."), systemImage: "exclamationmark.icloud")
                    } description: {
                        if let why { Text(why) }
                    } actions: {
                        Button { Task { await load() } } label: {
                            if loading { ProgressView() } else { Text(L("Try again", "Erneut versuchen")) }
                        }
                        .disabled(loading)
                    }
                } else if records.isEmpty {
                    ContentUnavailableView {
                        Label(L("No deploys yet.", "Noch keine Deploys."), systemImage: "clock.arrow.circlepath")
                    } actions: {
                        if let deploy { Button(L("Deploy …", "Deployen …"), action: deploy).buttonStyle(.borderedProminent) }
                    }
                }
                if records.count >= 2 { statsSection(records) }
                if query.isEmpty, let steps = HistoryOutage.steps(records, rollbacks: rollbacks) { outageSection(steps) }
                // What is live now stays on top as the point of reference, also when it is older than the rows shown.
                if let live = records.first(where: \.current), query.isEmpty {
                    Section(L("Live now", "Jetzt live")) { rowLink(live, blocked: blocked, typical: typical) }
                }
                ForEach(HistoryInsight.dayGroups(visible(records)), id: \.day) { day in
                    Section(HistoryRows.dayTitle(day)) {
                        ForEach(day.items) { r in rowLink(r, blocked: blocked, typical: typical) }
                    }
                }
                if !approvals.isEmpty && query.isEmpty && !NameMask.on {
                    Section(L("Approvals seen on this iPhone", "Auf diesem iPhone gesehene Freigaben")) {
                        ForEach(Array(approvals.enumerated()), id: \.offset) { _, a in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.detail).font(.callout)
                                Text([ISO8601DateFormatter().date(from: a.at).map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)) } ?? a.at,
                                      String(a.sha.prefix(7)), a.by].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if !records.isEmpty && visible(records).isEmpty {
                    if !query.isEmpty { ContentUnavailableView.search(text: query) }
                    else { ContentUnavailableView(HistoryRows.nothingShown(filter), systemImage: "line.3.horizontal.decrease.circle") }
                    if filter != .all || spanDays > 0 {
                        Button(L("Reset filter", "Filter zurücksetzen")) { filterRaw = HistoryFilter.all.rawValue; spanDays = 0 }
                    }
                }
                if records.count >= limit && limit < 60 && !store.offline {
                    Button { limit += 15; Task { await load() } } label: { Label(L("Load more", "Mehr laden"), systemImage: "arrow.down.circle") }
                }
            } else if store.offline {
                // Offline and nothing saved: said at once, not after a spinner that waits for nothing.
                Label(L("Offline, no saved history", "Offline, kein gespeicherter Verlauf"), systemImage: "wifi.slash").foregroundStyle(.secondary)
            } else {
                ForEach(0..<5, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "Ready · 2 min · 14:05")
                        Text(verbatim: "a1b2c3d Fix the login form").font(.caption)
                    }
                    .redacted(reason: .placeholder)
                    .accessibilityHidden(true)
                }
                Text(L("Loading history", "Verlauf wird geladen")).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(L("History", "Verlauf"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top) { VStack(spacing: 0) { filterBar; staleBanner } }
        .searchable(text: $query, prompt: L("Find a commit or state", "Commit oder Status suchen"))
        .searchFocused($searchFocus)
        .searchSuggestions {
            ForEach(HistoryRows.suggestions(records ?? [], query: query), id: \.self) { s in Text(s).searchCompletion(s) }
        }
        .background { keys }
        .navigationDestination(item: $opened) { id in
            if let r = records?.first(where: { $0.id == id }) { BuildLogView(store: store, project: project, record: r) }
        }
        .toolbar { toolbarContent }
        .task { if records == nil || (loadedAt.map { Date().timeIntervalSince($0) > 60 } ?? true) { await load() } }
        // The approvals this iPhone saw when a deploy went out, from its audit log.
        .task {
            let name = project.shownName
            approvals = await Task.detached { Self.approvalsSeen(name) }.value
        }
        .refreshable {
            await load()
            if !loadFailed { Haptics.success() }
        }
        // A rollback or deploy that ended moved "live now": read the list again and show what went live.
        // A canceled Face ID or a refusal ends `running` too: only a new live deploy is marked and said.
        .onChange(of: store.running[project.key] == nil) { _, done in
            guard done else { return }
            let before = records?.first(where: \.current)?.id
            Task { await load(); if records?.first(where: \.current)?.id != before { markLive() } }
        }
        .confirmationDialog(again.map(HistoryRows.rollbackTitle) ?? "",
                            isPresented: Binding(get: { again != nil }, set: { if !$0 { again = nil } }), titleVisibility: .visible,
                            presenting: again) { r in
            Button(HistoryRows.rollbackButton(project: project.shownName), role: .destructive) {
                AccessibilityNotification.Announcement(L("Going back to an earlier deploy", "Zurück zu einem früheren Deploy")).post()
                Task { await store.rollback(project, to: r.target) }
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { r in
            Text((DetailActionSection.freezeNote(store.feed).map { $0 + "\n" } ?? "") + HistoryRows.rollbackText(records: records, target: r, unlock: store.unlockName))
        }
    }

    /// The last ten approvals of a project in this iPhone's audit log, the newest first.
    nonisolated private static func approvalsSeen(_ name: String) -> [AuditLog.Row] {
        let event: String = AuditLog.Event.approvalSeen.rawValue
        let rows: [AuditLog.Row] = AuditLog.rows(AuditTrail.read())
        let seen: [AuditLog.Row] = rows.filter { $0.event == event && $0.name == name }
        return Array(seen.suffix(10).reversed())
    }

    /// ⌘F searches; on a marked row Return opens its log and ⌘C copies the commit.
    private var keys: some View {
        ZStack {
            Button("") { searchFocus = true }.keyboardShortcut("f")
            if width == .regular, !searchFocus, let r = records?.first(where: { $0.id == selected }) {
                Button("") { opened = r.id }.keyboardShortcut(.return, modifiers: [])
                if let s = r.sha { Button("") { Clip.copy(s) }.keyboardShortcut("c") }
            }
        }
        .opacity(0).accessibilityHidden(true)
    }

    /// The title with the project, so a split view on iPad says whose history this is.
    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            VStack(spacing: 0) {
                Text(L("History", "Verlauf")).font(.headline)
                Text(project.shownName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        }
        ToolbarItem(placement: .topBarTrailing) {
            let shown = records.map { visible($0) }
            Menu {
                if let records, let shown, let n = HistoryRows.shownCount(shown: shown.count, total: records.count) { Text(n) }
                Picker(L("Period", "Zeitraum"), selection: $spanDays) {
                    Text(L("All", "Alle")).tag(0)
                    Text(L("Last 7 days", "Letzte 7 Tage")).tag(7)
                    Text(L("Last 30 days", "Letzte 30 Tage")).tag(30)
                }
                if let shown, !shown.isEmpty {
                    // Ids, states, times, commits and titles only: no log lines, no keys. As a file for Numbers or Excel.
                    let name = LogLines.fileName(project.shownName, "history.csv")
                    ShareLink(item: CSVFile(name: name, text: HistoryFilter.csv(shown)), preview: SharePreview(name)) {
                        Label(L("Export as CSV", "Als CSV exportieren"), systemImage: "tablecells")
                    }.managedShare()
                }
            } label: {
                Image(systemName: filter == .all && spanDays == 0 && query.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }
            .accessibilityLabel(L("Filter and export", "Filtern und exportieren"))
            .accessibilityValue(filter.title + (spanDays > 0 ? ", " + L("last \(spanDays) days", "letzte \(spanDays) Tage") : ""))
        }
    }

    /// The filter as segments over the list: visible, one tap.
    private var filterBar: some View {
        Picker(L("Show", "Zeigen"), selection: $filterRaw) {
            ForEach(HistoryFilter.allCases) { Text($0.title).tag($0.rawValue) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
    }

    /// The refresh failed: what is shown is the last read, said on top and not between the rows.
    @ViewBuilder private var staleBanner: some View {
        if loadFailed && records?.isEmpty == false {
            Label(L("Could not refresh. This is the last state read.", "Konnte nicht aktualisieren. Das ist der zuletzt gelesene Stand.")
                  + (why.map { "\n" + $0 } ?? ""), systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(Color.warningText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal).padding(.vertical, 6)
                .background(.bar)
        }
    }

    private func rowLink(_ r: DeployRecord, blocked: String?, typical: TimeInterval?) -> some View {
        let canGo = r.reusable && blocked == nil
        return NavigationLink { BuildLogView(store: store, project: project, record: r) } label: { row(r, typical: typical) }
            .listRowBackground(highlight == r.id ? Color.green.opacity(0.15) : nil)
            // No full swipe: a flick must not open the rollback question. White on indigo stays readable.
            .swipeActions(allowsFullSwipe: false) {
                if canGo {
                    Button { again = r } label: { Label(L("Live again …", "Wieder live …"), systemImage: "arrow.uturn.backward") }.tint(.indigo)
                }
            }
            .swipeActions(edge: .leading) {
                if let s = r.sha { Button { Clip.copy(s) } label: { Label(L("Copy SHA", "SHA kopieren"), systemImage: "doc.on.doc") } }
            }
            .contextMenu {
                if r.reusable {
                    // Off with its reason instead of a menu that silently lacks the action.
                    Button(L("Live again …", "Wieder live …"), systemImage: "arrow.uturn.backward") { again = r }.disabled(!canGo)
                    if let blocked { Text(blocked) }
                }
                if let s = r.sha { Button(L("Copy commit", "Commit kopieren"), systemImage: "doc.on.doc") { Clip.copy(s) } }
                // The address holds the project's name: not while names are hidden.
                if !NameMask.on, let a = r.inspector, let u = URL(string: a), u.scheme == "https" {
                    Link(destination: u) { Label(L("Open in Vercel", "In Vercel öffnen"), systemImage: "safari") }
                    Button(L("Copy deploy URL", "Deploy-URL kopieren"), systemImage: "link") { Clip.copy(a) }
                }
                if let u = DetailCommits.commitURL(repo: project.foreignRepo ? nil : project.repo, sha: r.sha) {
                    Link(destination: u) { Label(L("Open commit on GitHub", "Commit auf GitHub öffnen"), systemImage: "arrow.up.right.square") }
                }
                if let u = DetailCommits.compareURL(repo: project.foreignRepo ? nil : project.repo, live: DeployCompare.before(r, in: records ?? []), head: r.sha) {
                    Link(destination: u) { Label(L("Compare with the deploy before", "Mit dem Deploy davor vergleichen"), systemImage: "arrow.left.arrow.right") }
                }
                if let pair = DeployCompare.withLive(r, in: records ?? []),
                   let u = DetailCommits.compareURL(repo: project.foreignRepo ? nil : project.repo, live: pair.base, head: pair.head) {
                    Link(destination: u) { Label(L("Commits between this and live", "Commits zwischen diesem und dem Live-Stand"), systemImage: "arrow.left.and.right") }
                }
                if !store.demo, let u = project.dashboardURL { Link(destination: u) { Label(L("Open dashboard", "Dashboard öffnen"), systemImage: "safari") } }
            } preview: {
                LogPreview(projectKey: project.key, deploy: r.id) { row(r, typical: typical) }
            }
            .accessibilityActions {
                if canGo { Button(L("Make live again", "Wieder live schalten")) { again = r } }
            }
    }

    /// After a rollback: the new "live now" row marked for a moment, and said.
    private func markLive() {
        guard let live = records?.first(where: \.current) else { return }
        AccessibilityNotification.Announcement(HistoryRows.liveAnnouncement(project: project.shownName, record: live)).post()
        withAnimation(reduceMotion ? nil : .default) { highlight = live.id }
        Task {
            try? await Task.sleep(for: .seconds(3))
            withAnimation(reduceMotion ? nil : .default) { highlight = nil }
        }
    }

    /// A failed read keeps what is shown (refresh) and says so (first load) instead of an empty list.
    private func load() async {
        generation += 1
        let g = generation
        // A failed read can still answer with the saved list: that one is shown, and said to be old.
        var failure: Error?
        loading = true
        let answer = await store.history(project, limit: limit, failed: { failure = $0 })
        guard g == generation else { return }
        loading = false
        why = failure.map { store.describe($0, project.provider) }
        withAnimation(reduceMotion ? nil : .default) {
            if let r = answer { records = r; loadFailed = failure != nil }
            else { loadFailed = true; if records == nil { records = [] } }
        }
        loadedAt = Date()
        // For the timeline and the marks: rollbacks this iPhone recorded, and the freezes it knows about.
        rollbacks = IncidentStore.all().filter { $0.project == project.key }.flatMap(\.events).filter { $0.kind == .rollback }.map(\.at)
        freezes = Freeze.timeline(mdm: ManagedConfig.current.freezeCalendar ?? [], team: store.demo ? [] : store.cachedTeamFreezes(project),
                                  macUntil: nil, now: Date()).spans
    }

    /// A number with its label, beside it while it fits and below it at accessibility sizes, with an info button
    /// that says how it is counted.
    @ViewBuilder private func metric(_ key: String, _ label: String, _ value: String, info: String, tint: Color? = nil) -> some View {
        let infoButton = Button { infoOpen = key } label: { Image(systemName: "info.circle") }
            .buttonStyle(.borderless)
            .accessibilityLabel(L("How is this counted?", "Wie wird das gezählt?"))
            .popover(isPresented: Binding(get: { infoOpen == key }, set: { if !$0 { infoOpen = nil } })) {
                Text(info).font(.callout).padding().frame(idealWidth: 300).presentationCompactAdaptation(.popover)
            }
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                HStack { Text(label); infoButton }
                Text(value).foregroundStyle(tint ?? .secondary)
            }
        } else {
            LabeledContent {
                Text(value).foregroundStyle(tint ?? .secondary)
            } label: {
                HStack { Text(label); infoButton }
            }
        }
    }

    /// Numbers from the deploys read here (IDEEN-72 B52); the history holds the last few, so they are "recent", not all time.
    @ViewBuilder private func statsSection(_ records: [DeployRecord]) -> some View {
        let st = DeployStats.from(records)
        Section {
            DisclosureGroup(isExpanded: $statsOpen) {
                buildChart(records)
                if let w = st.perWeek {
                    metric("week", L("Deploys per week", "Deploys pro Woche"), HistoryRows.perWeek(w, locale: appLocale),
                           info: L("Deploys read here, divided by the weeks between the first and the last.", "Die hier gelesenen Deploys, geteilt durch die Wochen zwischen dem ersten und dem letzten."))
                }
                if let f = st.failureRate {
                    metric("fail", L("Failure rate", "Fehlerquote"), HistoryRows.percent(f, locale: appLocale),
                           info: L("Failed builds among the finished ones read here.", "Fehlgeschlagene Builds unter den hier gelesenen fertigen."),
                           tint: HistoryRows.highFailureRate(f) ? Color.errorText : nil)
                }
                if let m = st.medianBuild {
                    metric("median", L("Typical build time (median)", "Typische Bauzeit (Median)"), DeployStats.duration(m),
                           info: L("The middle of the build times: half were faster, half slower.", "Die Mitte der Bauzeiten: die Hälfte war schneller, die Hälfte langsamer."))
                }
                if let g = HistoryTrend.lastGreen(records) {
                    LabeledContent(L("Last green", "Zuletzt grün"), value: ((g.at ?? g.finishedAt).map { relative($0) } ?? "") + (g.sha.map { " · " + String($0.prefix(7)) } ?? ""))
                }
                if let d = HistoryTrend.direction(HistoryTrend.buildSeconds(records)) {
                    Label(d == "slower" ? L("Builds are getting slower", "Builds werden langsamer") : L("Builds are getting faster", "Builds werden schneller"),
                          systemImage: d == "slower" ? "tortoise" : "hare").foregroundStyle(d == "slower" ? Color.warningText : Color.successText)
                }
                if let s = HistoryInsight.streakText(records) {
                    let bad = HistoryInsight.streak(records).failed > 0
                    Label(s, systemImage: bad ? "xmark.octagon" : "flame").foregroundStyle(bad ? Color.errorText : Color.successText)
                }
                if let e = HistoryInsight.extremes(records) {
                    LabeledContent(L("Fastest build", "Schnellster Build"), value: DeployStats.duration(e.fastest))
                    LabeledContent(L("Slowest build", "Langsamster Build"), value: DeployStats.duration(e.slowest))
                }
                if let wd = HistoryInsight.busiestWeekday(records), let name = HistoryInsight.weekdayName(wd) {
                    LabeledContent(L("Busiest day", "Häufigster Tag"), value: name)
                }
                if let t = st.recovery {
                    metric("recover", L("Time to recover", "Zeit bis zur Behebung"), DeployStats.duration(t),
                           info: L("From a failed deploy to the next one that went live.", "Von einem fehlgeschlagenen Deploy bis zum nächsten, der live ging."))
                }
            } label: {
                // The numbers count every deploy read, also while a filter narrows the rows below.
                Text(filter != .all || spanDays > 0 || !query.isEmpty ? L("Numbers · all deploys", "Kennzahlen · alle Deploys") : L("Numbers", "Kennzahlen")).font(.headline)
            }
        } footer: {
            Text(L("From the last \(records.count) deploys.", "Aus den letzten \(records.count) Deploys."))
        }
        .font(.callout)
    }

    private var lastGoodId: String? {
        Incident.lastGood((records ?? []).map { .init(id: $0.id, state: $0.state, at: $0.at, current: $0.current) })?.id
    }

    /// The build times of the deploys read here, oldest left: an outlier shows at a glance.
    @ViewBuilder private func buildChart(_ records: [DeployRecord]) -> some View {
        let points: [(i: Int, min: Double, failed: Bool)] = records.reversed().enumerated().compactMap { i, r in
            guard let a = r.at, let b = r.finishedAt, b > a else { return nil }
            return (i, b.timeIntervalSince(a) / 60, r.failed)
        }
        if points.count >= 3 {
            Chart(points, id: \.i) { p in
                BarMark(x: .value(L("Deploy", "Deploy"), p.i), y: .value(L("Minutes", "Minuten"), p.min))
                    .foregroundStyle(p.failed ? Color.errorText : Color.accentColor)
            }
            .chartXAxis(.hidden)
            .frame(height: 70)
            .accessibilityLabel(L("Build times of the last deploys", "Bauzeiten der letzten Deploys"))
        }
    }

    private func row(_ r: DeployRecord, typical: TimeInterval?) -> some View {
        let scale = AdaptiveLayout.TextScale(typeSize)
        let compare = r.failed ? nil : BuildCompare.of(r, typical: typical)
        let tint = r.failed ? Color.errorText : r.current ? Color.successText : Color.secondary
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label(PhoneProject.stateWord(r.state), systemImage: HistoryRows.stateIcon(r)).foregroundStyle(tint)
                if r.current {
                    Text(L("live now", "jetzt live")).font(.caption.bold()).foregroundStyle(Color.successText)
                        .padding(.horizontal, 6).background(Color.green.opacity(0.15), in: Capsule())
                }
                // The deploy a rollback would go back to: the newest good one that is not live (IDEEN-74 1064).
                if !r.current, r.id == lastGoodId {
                    Label(L("last good", "letzter guter Stand"), systemImage: "checkmark.seal").font(.caption).foregroundStyle(Color.successText)
                }
                Spacer()
                if let a = r.at, let b = r.finishedAt, b > a { Text(DeployStats.duration(b.timeIntervalSince(a))).font(.caption).foregroundStyle(.secondary) }
                else if let a = r.at, HistoryRows.running(r) {
                    TimelineView(.periodic(from: .now, by: 30)) { t in
                        Text(HistoryRows.runningFor(since: a, now: t.date)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                // The day is the section's title: the row says the time of day.
                if let a = r.at { Text(a.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))).font(.caption).foregroundStyle(.secondary) }
            }
            // "as usual" says nothing: only faster or slower is shown, slower in the warning colour.
            if let c = compare, c != .usual {
                Text(c.text).font(.caption2).foregroundStyle({ if case .slower = c { return Color.warningText } else { return Color.secondary } }())
            }
            HStack(spacing: 6) {
                if let s = r.sha { Text(s.prefix(7)).monospaced().font(.caption) }
                if let t = r.title { Text(t).font(.caption).lineLimit(AdaptiveLayout.titleLines(scale)) }
            }.foregroundStyle(.secondary)
            marks(r)
            // Who started it, as the host says it (Vercel; Render does not).
            if let c = r.creator, !NameMask.on { Text(L("By \(c)", "Von \(c)")).font(.caption).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(r, compare: compare))
    }

    /// What this iPhone knows about a deploy beyond its state.
    private func markWords(_ r: DeployRecord) -> [String] {
        var out: [String] = []
        if HistoryOutage.rolledBack(r, in: records ?? [], rollbacks: rollbacks) { out.append(L("already rolled back", "schon zurückgerollt")) }
        if let a = r.at, freezes.contains(where: { $0.start <= a && a < $0.end }) { out.append(L("deployed in a freeze", "im Freeze-Fenster deployt")) }
        return out
    }

    @ViewBuilder private func marks(_ r: DeployRecord) -> some View {
        let words = markWords(r)
        if !words.isEmpty {
            Label(words.joined(separator: " · "), systemImage: "info.circle").font(.caption).foregroundStyle(Color.warningText)
        }
    }

    /// Failed, rolled back, green again: the last outage at a glance.
    private func outageSection(_ steps: [HistoryOutage.Step]) -> some View {
        Section(L("Last outage", "Letzter Ausfall")) {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                LabeledContent {
                    Text(s.at.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)))
                } label: {
                    Label(Self.stepWord(s.kind) + (s.sha.map { " " + String($0.prefix(7)) } ?? ""),
                          systemImage: s.kind == .failed ? "xmark.octagon.fill" : s.kind == .rollback ? "arrow.uturn.backward" : "checkmark.circle.fill")
                }
            }
        }
    }

    private static func stepWord(_ k: HistoryOutage.Kind) -> String {
        switch k {
        case .failed: return L("Failed", "Fehlgeschlagen")
        case .rollback: return L("Rolled back", "Zurückgerollt")
        case .green: return L("Green again", "Wieder grün")
        }
    }

    /// The row as a sentence: "Live now, built in 2 minutes, 3 hours ago, commit a 1 b 2 c 3 d: fix login".
    private func spoken(_ r: DeployRecord, compare: BuildCompare?) -> String {
        var parts = [r.current ? L("Live now", "Jetzt live") : PhoneProject.stateWord(r.state)]
        if let a = r.at, let b = r.finishedAt, b > a { parts.append(L("built in ", "gebaut in ") + DeployStats.duration(b.timeIntervalSince(a))) }
        if let c = compare, c != .usual { parts.append(c.text) }
        parts += markWords(r)
        if let a = r.at { parts.append(relative(a)) }
        if let c = r.creator, !NameMask.on { parts.append(L("by \(c)", "von \(c)")) }
        if let s = r.sha { parts.append(L("commit ", "Commit ") + LogLines.spelled(String(s.prefix(7)))) }
        return parts.joined(separator: ", ") + (r.title.map { ": " + $0 } ?? "")
    }
}

/// The long press: the row with the end of its saved log, if one is on the phone. Nothing is read from a host.
private struct LogPreview<Row: View>: View {
    let projectKey: String
    let deploy: String
    @ViewBuilder let row: () -> Row

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row()
            if let log = LogCache.load(projectKey, deploy: deploy) {
                Text(verbatim: log.lines.suffix(8).joined(separator: "\n")).font(.caption2.monospaced()).lineLimit(8)
            }
        }
        .padding()
        .frame(idealWidth: 340, alignment: .leading)
    }
}

extension PhoneStore {
    /// The state as text, for a chat or a ticket (the wording is HistoryRows.shareText).
    var shareText: String {
        HistoryRows.shareText(entries: projects.filter { $0.group != .live }.map { "\($0.shownName) (\($0.provider.rawValue)): \($0.stateText)" },
                              waitingPRs: waitingPRs, waitingProjects: waiting.count, demo: demo)
    }
}
