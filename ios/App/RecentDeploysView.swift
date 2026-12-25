// Recent deploys of all projects in one timeline, newest first, grouped by day (read only).
// Filters, titles, the spoken line and the shared text are in RecentDeploysRules.swift (IDEEN-74 B 863-910).

import SwiftUI

struct RecentDeploysView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var read: [String: [DeployRecord]] = [:]
    /// Projects read afresh in this visit; the others show the saved list.
    @State private var fresh: Set<String> = []
    @State private var loading = true
    @State private var unread: [String] = []
    /// The newest read: a pull to refresh while the first one runs leaves only one writing the list.
    @State private var generation = 0
    @State private var filter = RecentDeploys.Filter.all
    @State private var provider: ProviderKind?
    @State private var search = ""
    @AppStorage("recentDays") private var period = 7
    @State private var selected: String?
    @State private var path: [Dest] = []

    enum Dest: Hashable { case log(String), history(String) }

    var body: some View {
        let byKey = Dictionary(store.projects.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let days = timeline(byKey)
        Group {
            if width == .regular {
                // iPad: the list on the left, the log of the selected deploy on the right; arrows and Return move through it.
                NavigationSplitView {
                    list(days, byKey: byKey)
                } detail: {
                    if let id = selected, let item = days.lazy.flatMap(\.items).first(where: { $0.id == id }), let p = byKey[item.projectKey] {
                        BuildLogView(store: store, project: p, record: item.record)
                    } else {
                        ContentUnavailableView(L("No deploy selected", "Kein Deploy ausgewählt"), systemImage: "doc.text.magnifyingglass")
                    }
                }
            } else {
                NavigationStack(path: $path) {
                    list(days, byKey: byKey)
                        .navigationDestination(for: Dest.self) { d in destination(d, days: days, byKey: byKey) }
                }
                // A tap: the log of a failure, the project of anything else.
                .onChange(of: selected) { _, id in
                    guard let id, let item = days.lazy.flatMap(\.items).first(where: { $0.id == id }) else { return }
                    selected = nil
                    if item.record.failed { path.append(.log(id)) } else if let p = byKey[item.projectKey] { open(p) }
                }
            }
        }
        // Read again when the period starts or stops needing longer histories.
        .task(id: period > 7) { await load() }
        // Room for a log opened from here: a half sheet that grows, and a page-sized one on iPad.
        .presentationDetents([.medium, .large])
        .presentationSizing(.page)
    }

    // MARK: The list

    private func list(_ days: [DeployTimeline.Day], byKey: [String: PhoneProject]) -> some View {
        List(selection: $selected) {
            if let text = RecentDeploys.unreadText(unread) {
                Section {
                    Label(text, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.warningText)
                    Button(L("Try again", "Erneut versuchen")) { Task { await load() } }.disabled(loading || store.offline)
                }
            }
            if store.offline {
                Label(L("Offline: saved lists only", "Offline: nur gespeicherte Listen"), systemImage: "wifi.slash").font(.footnote).foregroundStyle(.secondary)
            }
            if days.isEmpty {
                if loading {
                    // Rows in the shape of the real ones while the first lists are read.
                    Section {
                        ForEach(0..<5, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: "shop-web").font(.headline)
                                Text(verbatim: "Ready · Fix the login form").font(.caption)
                            }
                            .redacted(reason: .placeholder)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L("Loading history", "Verlauf wird geladen"))
                } else if store.projects.isEmpty {
                    ContentUnavailableView {
                        Label(L("No projects yet", "Noch keine Projekte"), systemImage: "key")
                    } description: {
                        Text(L("Add a key in Settings.", "Schlüssel in den Einstellungen hinzufügen."))
                    }
                } else if !search.isEmpty { ContentUnavailableView.search(text: search) }
                else if filter != .all || provider != nil {
                    ContentUnavailableView {
                        Label(filter == .failed ? L("No failed deploys in the last \(period) days", "Keine fehlgeschlagenen Deploys in den letzten \(period) Tagen")
                              : L("No matching deploys in the last \(period) days", "Keine passenden Deploys in den letzten \(period) Tagen"),
                              systemImage: "line.3.horizontal.decrease.circle")
                    } actions: {
                        Button(L("Reset filter", "Filter zurücksetzen")) { filter = .all; provider = nil }
                    }
                } else {
                    ContentUnavailableView {
                        Label(L("No deploys in the last \(period) days", "Keine Deploys in den letzten \(period) Tagen"), systemImage: "clock")
                    } description: {
                        Text(store.projects.count > RecentDeploys.freshCount
                             ? L("Only the \(RecentDeploys.freshCount) most recently active projects were read now, the others from their saved history. Open a project to load its history.",
                                 "Frisch gelesen wurden nur die \(RecentDeploys.freshCount) zuletzt aktiven Projekte, die übrigen aus ihrem gespeicherten Verlauf. Öffne ein Projekt, um seinen Verlauf zu laden.")
                             : L("Deploys appear after a history was loaded.", "Deploys erscheinen, sobald ein Verlauf geladen wurde."))
                    }
                }
            }
            workingNow
            // The overview heads today's section; without a deploy today it stands alone (when there is something to say).
            if !days.contains(where: { $0.label == .today }), !loading || !days.isEmpty, glanceWorth() {
                Section { glance() } header: { Text(L("Today", "Heute")) }
            }
            ForEach(days) { day in
                Section {
                    if day.label == .today, glanceWorth() { glance() }
                    ForEach(day.items) { item in itemRow(item, byKey: byKey) }
                } header: {
                    HStack(spacing: 4) {
                        if day.failures > 0 { Image(systemName: "xmark.octagon.fill").foregroundStyle(Color.errorText).accessibilityHidden(true) }
                        Text(RecentDeploys.dayTitle(day))
                    }
                }
            }
            if !days.isEmpty, cut(days) {
                Text(DeployTimeline.truncatedNote).font(.caption).foregroundStyle(.secondary)
            }
            if !loading, !store.offline, store.projects.count > RecentDeploys.freshCount {
                Text(L("Read afresh: the \(RecentDeploys.freshCount) most recently active projects; the others from their saved lists.",
                       "Frisch gelesen: die \(RecentDeploys.freshCount) zuletzt aktiven Projekte; die übrigen aus ihren gespeicherten Listen."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .searchable(text: $search, prompt: L("Project or commit", "Projekt oder Commit"))
        .refreshable { await load(); Haptics.success() }
        .navigationTitle(L("Recent deploys", "Letzte Deploys"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(L("Recent deploys", "Letzte Deploys")).font(.headline)
                    Text(RecentDeploys.periodTitle(period)).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            ToolbarItem(placement: .topBarLeading) { filterMenu(days) }
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.cancelAction)
                    // ⌘W closes the sheet too.
                    .background(Button("") { dismiss() }.keyboardShortcut("w", modifiers: .command).opacity(0).accessibilityHidden(true))
            }
        }
    }

    @ViewBuilder private func itemRow(_ item: DeployTimeline.Item, byKey: [String: PhoneProject]) -> some View {
        if let p = byKey[item.projectKey] {
            row(item, project: p)
                .tag(item.id)
                .contextMenu {
                    Button(L("Open the project", "Projekt öffnen"), systemImage: "arrow.up.forward.app") { open(p) }
                    Button(L("Build log", "Build-Log"), systemImage: "doc.text") { show(.log(item.id)) }
                    Button(L("History", "Verlauf"), systemImage: "clock.arrow.circlepath") { show(.history(p.key)) }
                    if let sha = item.record.sha { Button(L("Copy commit", "Commit kopieren"), systemImage: "doc.on.doc") { Clip.copy(sha) } }
                    if !store.demo, let url = p.dashboardURL { Link(destination: url) { Label(L("Open dashboard", "Dashboard öffnen"), systemImage: "safari") } }
                }
                .accessibilityAction(named: L("Open the project", "Projekt öffnen")) { open(p) }
                .accessibilityAction(named: L("Build log", "Build-Log")) { show(.log(item.id)) }
                .accessibilityHint(item.record.failed ? L("Opens the build log", "Öffnet das Build-Log") : L("Opens the project", "Öffnet das Projekt"))
        } else {
            // Removed or hidden since: shown, but greyed and not tappable.
            row(item, project: nil).foregroundStyle(.secondary).selectionDisabled()
        }
    }

    @ViewBuilder private func destination(_ d: Dest, days: [DeployTimeline.Day], byKey: [String: PhoneProject]) -> some View {
        switch d {
        case .log(let id):
            if let item = days.lazy.flatMap(\.items).first(where: { $0.id == id }), let p = byKey[item.projectKey] {
                BuildLogView(store: store, project: p, record: item.record)
            }
        case .history(let key):
            if let p = byKey[key] { DeployHistoryView(store: store, project: p) }
        }
    }

    private func filterMenu(_ days: [DeployTimeline.Day]) -> some View {
        Menu {
            Picker(L("Show", "Zeigen"), selection: $filter) {
                ForEach(RecentDeploys.Filter.allCases, id: \.self) { Text(RecentDeploys.filterTitle($0)).tag($0) }
            }
            Picker(L("Platform", "Plattform"), selection: $provider) {
                Text(L("All platforms", "Alle Plattformen")).tag(ProviderKind?.none)
                ForEach(ProviderKind.allCases, id: \.self) { Text($0.rawValue).tag(ProviderKind?.some($0)) }
            }
            Picker(L("Period", "Zeitraum"), selection: $period) {
                ForEach(RecentDeploys.periods, id: \.self) { Text(RecentDeploys.periodTitle($0)).tag($0) }
            }
            if !days.isEmpty {
                ShareLink(item: RecentDeploys.shareText(days)) { Label(L("Share as text", "Als Text teilen"), systemImage: "text.alignleft") }.managedShare()
            }
        } label: {
            Image(systemName: filter == .all && provider == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel(L("Filter", "Filter"))
    }

    private func show(_ d: Dest) {
        if width == .regular, case .log(let id) = d { selected = id } else { path.append(d) }
    }

    private func open(_ p: PhoneProject) {
        store.openKey = p.key
        dismiss()
    }

    // MARK: Today at a glance

    /// Who is building what right now, from the lists read in this visit (a saved list may show a build long over).
    @ViewBuilder private var workingNow: some View {
        let sources: [(project: String, records: [DeployRecord])] = store.projects.filter { fresh.contains($0.key) }.map { (project: $0.shownName, records: read[$0.key] ?? []) }
        let groups = TeamDaily.byStarter(RecentDeploys.running(sources, shown: { PrivacyMode.shownAuthor($0) }))
        if !groups.isEmpty {
            Section(L("Building now", "Baut gerade")) {
                ForEach(groups, id: \.0) { starter, builds in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(starter == "?" ? L("Unknown", "Unbekannt") : starter).font(.headline)
                        Text(builds.map(\.project).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Today's numbers, whatever the filter and the search show below.
    private var todayCounts: (live: Int, failed: Int, canceled: Int) {
        let all = store.projects.compactMap { p in read[p.key].map { DeployTimeline.Source(key: p.key, name: p.shownName, records: $0, provider: p.provider) } }
        return DeployTimeline.today(DeployTimeline.build(all, now: Date(), days: 1, limit: .max))
    }

    private func glanceWorth() -> Bool {
        let t = todayCounts
        return RecentDeploys.glanceWorthShowing(live: t.live, failed: t.failed, waiting: store.projects.waitingOnly.count)
    }

    /// The day at a glance: what went live, what failed, what waits. A tap on a number filters the list.
    @ViewBuilder private func glance() -> some View {
        let t = todayCounts, waiting = store.projects.waitingOnly
        Button { filter = filter == .live ? .all : .live } label: {
            LabeledContent(L("Went live", "Live gegangen"), value: "\(t.live)")
        }
        .foregroundStyle(.primary)
        .accessibilityHint(L("Shows only deploys that went live", "Zeigt nur Deploys, die live gingen"))
        Button { filter = filter == .failed ? .all : .failed } label: {
            LabeledContent(L("Failed", "Fehlgeschlagen")) {
                Text("\(t.failed)").foregroundStyle(t.failed > 0 ? Color.errorText : Color.secondary)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityHint(L("Shows only failed deploys", "Zeigt nur fehlgeschlagene Deploys"))
        LabeledContent(L("Waiting", "Warten"), value: plural(waiting.count, ("project", "Projekt"), ("projects", "Projekte")))
        if !waiting.isEmpty {
            let c = RecentDeploys.chips(waiting.map(\.shownName))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(zip(c.names, waiting.prefix(c.names.count))), id: \.1.key) { name, p in
                        Button { open(p) } label: { Text(name).frame(minHeight: 30) }.buttonStyle(.bordered)
                            .accessibilityHint(L("Opens the project", "Öffnet das Projekt"))
                    }
                    if c.more > 0 { Text("+\(c.more)").font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
    }

    // MARK: A deploy

    private func row(_ item: DeployTimeline.Item, project p: PhoneProject?) -> some View {
        let r = item.record
        let scale = AdaptiveLayout.TextScale(size)
        let name = HStack(spacing: 4) {
            if let p { Image(systemName: DetailStatus.platformSymbol(p.provider)).font(.caption).foregroundStyle(.secondary) }
            Text(item.projectName).font(.headline).lineLimit(AdaptiveLayout.titleLines(scale))
        }
        let time = Text(item.at.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
                        + (RecentDeploys.duration(r).map { " · " + $0 } ?? "")).font(.caption).foregroundStyle(.secondary)
        return VStack(alignment: .leading, spacing: 2) {
            // Side by side while both fit; at accessibility sizes the time goes under the name.
            if AdaptiveLayout.timeBesideName(scale) { HStack { name; Spacer(); time } }
            else { name; time }
            HStack(spacing: 6) {
                Label { Text(PhoneProject.stateWord(r.state)) } icon: {
                    Image(systemName: r.failed ? "xmark.circle.fill" : RecentDeploys.wentLive(r) ? "checkmark.circle.fill" : "circle.dashed")
                }
                .foregroundStyle(r.failed ? Color.errorText : r.current ? Color.successText : Color.secondary)
                if r.current {
                    Text(L("live now", "jetzt live")).font(.caption2.weight(.semibold)).foregroundStyle(Color.successText)
                        .padding(.horizontal, 5).padding(.vertical, 1).background(Color.successText.opacity(0.12), in: Capsule())
                }
                if let s = RecentDeploys.shortSha(r) { Text(s).monospaced() }
                if let t = r.title { Text(t).lineLimit(AdaptiveLayout.titleLines(scale)) }
            }
            .font(.caption).foregroundStyle(.secondary)
            if p == nil { Text(L("no longer listed", "nicht mehr gelistet")).font(.caption2).foregroundStyle(.secondary) }
            else if !fresh.contains(item.projectKey), !loading || store.offline { Text(L("saved", "gespeichert")).font(.caption2).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RecentDeploys.spoken(name: item.projectName, r, at: item.at) + (p == nil ? L(", no longer listed", ", nicht mehr gelistet") : ""))
    }

    // MARK: Reading

    /// The longer periods read and show more.
    private var readPerProject: Int { period > 7 ? 50 : 15 }
    private var shownAtMost: Int { period > 7 ? 400 : 60 }

    private var narrowed: [DeployTimeline.Source] {
        let sources = store.projects.compactMap { p in read[p.key].map { DeployTimeline.Source(key: p.key, name: p.shownName, records: $0, provider: p.provider) } }
        return RecentDeploys.narrow(sources, filter: filter, search: search)
    }

    private func timeline(_ byKey: [String: PhoneProject]) -> [DeployTimeline.Day] {
        DeployTimeline.build(narrowed, now: Date(), days: period, limit: shownAtMost, provider: provider)
    }

    /// Deploys are missing: more than the list shows, or a project's history ends inside the period.
    private func cut(_ days: [DeployTimeline.Day]) -> Bool {
        let first = Date().addingTimeInterval(-Double(period - 1) * 86400)
        return DeployTimeline.page(narrowed, now: Date(), days: period, limit: shownAtMost, provider: provider).truncated
            || read.values.contains { r in r.count >= readPerProject && r.allSatisfy { ($0.at ?? .distantPast) >= first } }
    }

    /// The saved lists first (read off the main thread), then the most recently active projects once more, four at a time;
    /// the list grows as each one answers. Offline: the saved lists only.
    private func load() async {
        generation += 1
        let g = generation
        unread = []; loading = true
        let keys = store.projects.map(\.key)
        let cached = await Task.detached(priority: .userInitiated) {
            Dictionary(keys.compactMap { k in HistoryCache.load(k).map { (k, $0) } }, uniquingKeysWith: { a, _ in a })
        }.value
        guard g == generation else { return }
        read = cached
        if store.offline { loading = false; return }
        let recent = store.projects.sorted(by: { ($0.latestAt ?? .distantPast) > ($1.latestAt ?? .distantPast) }).prefix(RecentDeploys.freshCount)
        let phone = store, limit = readPerProject
        var failed: [String] = []
        // At most four at a time: each answer lands as soon as it comes.
        await withTaskGroup(of: (PhoneProject, [DeployRecord]?, Bool).self) { group in
            func take(_ answer: (PhoneProject, [DeployRecord]?, Bool)) {
                let (p, r, bad) = answer
                guard g == generation else { return }
                if bad { failed.append(p.shownName) } else { fresh.insert(p.key) }
                if let r { withAnimation(reduceMotion ? nil : .default) { read[p.key] = r } }
            }
            var running = 0
            for p in recent {
                if running >= RecentDeploys.parallel, let answer = await group.next() { take(answer); running -= 1 }
                group.addTask { @MainActor in
                    var bad = false
                    let r = await phone.history(p, quiet: true, limit: limit, failed: { _ in bad = true })
                    return (p, r, bad)
                }
                running += 1
            }
            for await answer in group { take(answer) }
        }
        guard g == generation else { return }
        unread = failed
        loading = false
    }
}
