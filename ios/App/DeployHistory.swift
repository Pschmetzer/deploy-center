// Recent deploys of a project, the build log and the commit row.

import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// The last deploys of one project: state, time, commit; a built one can go live again.
struct DeployHistoryView: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    @State private var records: [DeployRecord]?
    @State private var again: DeployRecord?
    @State private var filter = HistoryFilter.all
    @State private var query = ""
    /// The list could not be read: that is not "no deploys yet".
    @State private var loadFailed = false
    /// The newest read: a pull to refresh during the first load must not be overwritten by the slower answer.
    @State private var generation = 0
    /// The project as listed now (the one passed in is from when the view opened).
    private var current: PhoneProject { store.projects.first { $0.key == project.key } ?? project }
    /// As the detail's "Roll back": not while offline, paused, building or already working on it.
    private var canGoBack: Bool { !current.paused && !current.building && store.running[project.key] == nil && !store.offline }

    var body: some View {
        List {
            if let records {
                if records.isEmpty && loadFailed {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("The history could not be loaded.", "Der Verlauf konnte nicht geladen werden.")).foregroundStyle(.secondary)
                        Button(L("Try again", "Erneut versuchen")) { Task { await load() } }
                    }
                } else if records.isEmpty { Text(L("No deploys yet.", "Noch keine Deploys.")).foregroundStyle(.secondary) }
                else if loadFailed {
                    // The refresh failed: what is shown is the last read, and the list says so.
                    Label(L("Could not refresh. This is the last state read.", "Konnte nicht aktualisieren. Das ist der zuletzt gelesene Stand."),
                          systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.warningText)
                }
                if records.count >= 2 { statsSection(records) }
                ForEach(HistoryInsight.days(HistoryInsight.search(filter.apply(records), query)), id: \.day) { day in
                Section(day.day.formatted(Date.FormatStyle(date: .abbreviated).locale(appLocale))) {
                ForEach(day.items) { r in
                    NavigationLink { BuildLogView(store: store, project: project, record: r) } label: { row(r) }
                        .swipeActions {
                            if r.reusable && canGoBack {
                                Button(L("Live again …", "Wieder live …")) { again = r }.tint(.orange)
                            }
                        }
                        .contextMenu {
                            if r.reusable && canGoBack {Button(L("Live again …", "Wieder live …"), systemImage: "arrow.uturn.backward") { again = r } }
                        }
                }
                }
                }
            } else { HStack { Spacer(); ProgressView().accessibilityLabel(L("Loading history", "Verlauf wird geladen")); Spacer() } }
        }
        .navigationTitle(L("History", "Verlauf"))
        .searchable(text: $query, prompt: L("Find a commit or state", "Commit oder Status suchen"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker(L("Show", "Zeigen"), selection: $filter) { ForEach(HistoryFilter.allCases) { Text($0.title).tag($0) } }
                    if let records, !records.isEmpty {
                        // Ids, states, times, commits and titles only: no log lines, no keys.
                        ShareLink(item: HistoryFilter.csv(filter.apply(records)), subject: Text(project.shownName)) {
                            Label(L("Export as CSV", "Als CSV exportieren"), systemImage: "tablecells")
                        }
                    }
                } label: { Image(systemName: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
                    .accessibilityLabel(L("Filter and export", "Filtern und exportieren"))
            }
        }
        .task { await load() }
        .refreshable { await load() }
        // A rollback or deploy that ended moved "live now": read the list again.
        .onChange(of: store.running[project.key] == nil) { _, done in if done { Task { await load() } } }
        .confirmationDialog(L("Make this deploy live again?", "Diesen Deploy wieder live schalten?"),
                            isPresented: Binding(get: { again != nil }, set: { if !$0 { again = nil } }), titleVisibility: .visible,
                            presenting: again) { r in
            Button(L("Make live again", "Wieder live schalten"), role: .destructive) {
                Task { await store.rollback(project, to: r.target) }
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { r in
            let span = records.flatMap { HistoryInsight.rollbackSpan($0, target: r.id) }
            Text((r.title.map { L("\"\($0)\"", "„\($0)“") } ?? L("This deploy", "Dieser Deploy"))
                 + L(" goes live again. Asks for \(store.unlockName).", " geht wieder live. Fragt nach \(store.unlockName).")
                 + (span.map { (n: Int) -> String in n > 0 ? " " + plural(n, ("newer deploy is then no longer live.", "neuerer Deploy ist dann nicht mehr live."), ("newer deploys are then no longer live.", "neuere Deploys sind dann nicht mehr live.")) : "" } ?? "")
                 + (HistoryInsight.oldTarget(r) ? L(" It is more than 30 days old: check the database and the APIs it uses.", " Er ist über 30 Tage alt: Datenbank und genutzte Schnittstellen prüfen.") : ""))
        }
    }

    /// A failed read keeps what is shown (refresh) and says so (first load) instead of an empty list.
    private func load() async {
        generation += 1
        let g = generation
        // A failed read can still answer with the saved list: that one is shown, and said to be old.
        var failed = false
        let answer = await store.history(project, failed: { failed = true })
        guard g == generation else { return }
        if let r = answer { records = r; loadFailed = failed }
        else { loadFailed = true; if records == nil { records = [] } }
    }

    /// Numbers from the deploys read here (IDEEN-72 B52); the history holds the last 15, so they are "recent", not all time.
    @ViewBuilder private func statsSection(_ records: [DeployRecord]) -> some View {
        let st = DeployStats.from(records)
        Section(L("Numbers", "Kennzahlen")) {
            if let w = st.perWeek { LabeledContent(L("Deploys per week", "Deploys pro Woche"), value: String(format: "%.1f", w)) }
            if let f = st.failureRate { LabeledContent(L("Failed", "Fehlgeschlagen"), value: "\(Int((f * 100).rounded())) %") }
            if let m = st.medianBuild { LabeledContent(L("Typical build time (median)", "Typische Bauzeit (Median)"), value: DeployStats.duration(m)) }
            if let g = HistoryTrend.lastGreen(records) {
                LabeledContent(L("Last green", "Zuletzt grün"), value: ((g.at ?? g.finishedAt).map { relative($0) } ?? "") + (g.sha.map { " · " + String($0.prefix(7)) } ?? ""))
            }
            if let d = HistoryTrend.direction(HistoryTrend.buildSeconds(records)) {
                Label(d == "slower" ? L("Builds are getting slower", "Builds werden langsamer") : L("Builds are getting faster", "Builds werden schneller"),
                      systemImage: d == "slower" ? "tortoise" : "hare").foregroundStyle(d == "slower" ? Color.warningText : Color.successText)
            }
            if let s = HistoryInsight.streakText(records) { Label(s, systemImage: "flame").foregroundStyle(HistoryInsight.streak(records).failed > 0 ? Color.errorText : Color.successText) }
            if let e = HistoryInsight.extremes(records) { LabeledContent(L("Fastest / slowest", "Schnellster / langsamster"), value: DeployStats.duration(e.fastest) + " / " + DeployStats.duration(e.slowest)) }
            if let wd = HistoryInsight.busiestWeekday(records) { LabeledContent(L("Busiest day", "Häufigster Tag"), value: Calendar.current.weekdaySymbols[wd - 1]) }
            if let t = st.recovery { LabeledContent(L("Time to recover", "Zeit bis zur Behebung"), value: DeployStats.duration(t)) }
        }
        .font(.callout)
    }

    private func row(_ r: DeployRecord) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(PhoneProject.stateWord(r.state)).foregroundStyle(r.failed ? Color.errorText : r.current ? Color.successText : Color.secondary)
                if r.current { Text(L("live now", "jetzt live")).font(.caption).foregroundStyle(Color.successText) }
                Spacer()
                if let a = r.at, let b = r.finishedAt, b > a { Text(DeployStats.duration(b.timeIntervalSince(a))).font(.caption).foregroundStyle(.secondary) }
                if let a = r.at { Text(relative(a)).font(.caption).foregroundStyle(.secondary) }
            }
            if let c = BuildCompare.of(r, typical: BuildTime.typical(records ?? [])), r.failed == false {
                Text(c.text).font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if let s = r.sha { Text(s.prefix(7)).monospaced().font(.caption) }
                if let t = r.title { Text(t).font(.caption).lineLimit(1) }
            }.foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Build output around the first error, with secrets masked. Copy takes the whole masked log.
struct BuildLogView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    let record: DeployRecord?
    @State private var log: BuildLog?
    @State private var copied = false
    /// Read the log again every few seconds while the build runs (IDEEN-72 B37); off by default, stops with the view.
    @State private var following = false
    private var running: Bool { (store.projects.first { $0.key == project.key } ?? project).building }
    /// Filters the lines shown (the copied and shared text stays the whole masked log).
    @State private var find = ""
    /// The whole masked log instead of the part around the error.
    @State private var showAll = false

    private func shown(_ log: BuildLog) -> (lines: [String], errorAt: Int?) {
        // A search looks through the whole log, not only the part around the error.
        guard showAll || !find.isEmpty, !log.full.isEmpty else { return (log.lines, log.errorAt) }
        let lines = log.full.components(separatedBy: "\n")
        let first = log.errorAt.flatMap { i in log.lines.indices.contains(i) ? log.lines[i] : nil }
        return (lines, first.flatMap { lines.firstIndex(of: $0) })
    }

    /// A pull to refresh keeps the log on screen: clearing it swaps out the view that owns `.refreshable`, and
    /// SwiftUI then cancels the refresh ("Canceled." instead of a fresh log).
    private func load(clear: Bool = true) async { if clear { log = nil }; log = await store.buildLog(project, record) }

    var body: some View {
        Group {
            if let log {
                if let problem = log.problem {
                    ContentUnavailableView {
                        Label(L("No log", "Kein Log"), systemImage: "doc.text.magnifyingglass")
                    } description: { Text(problem) } actions: {
                        // A log that is not there yet (a deploy that just started) or a failed read: ask again (IDEEN-12 C50).
                        Button(L("Try again", "Erneut versuchen")) { Task { await load() } }
                    }
                } else {
                    let view = shown(log)
                    ScrollViewReader { scroller in
                    ScrollView {
                        if !find.isEmpty && !view.lines.contains(where: { $0.localizedCaseInsensitiveContains(find) }) {
                            ContentUnavailableView.search(text: find)
                        }
                        let counts = HistoryInsight.logCounts(log.lines)
                        if counts.errors + counts.warnings > 0 {
                            Text(plural(counts.errors, ("error line", "Fehlerzeile"), ("error lines", "Fehlerzeilen")) + ", " + plural(counts.warnings, ("warning line", "Warnzeile"), ("warning lines", "Warnzeilen"))).font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                        }
                        if let hint = FailureHint.hint(lines: log.lines, errorAt: log.errorAt) {
                            HintCard(hint: hint)
                        }
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(view.lines.enumerated()), id: \.offset) { i, l in
                                if find.isEmpty || l.localizedCaseInsensitiveContains(find) {
                                    Text(l.isEmpty ? " " : l).font(.caption.monospaced())
                                        .foregroundStyle(i == view.errorAt ? .red : .primary)
                                        .fontWeight(i == view.errorAt ? .bold : .regular)
                                        // Colour is no information for VoiceOver: the first error line says so (IDEEN-12 C45).
                                        .accessibilityLabel(i == view.errorAt ? L("Error: ", "Fehler: ") + l : l)
                                        .accessibilityAddTraits(i == view.errorAt ? .isHeader : [])
                                        .id(i)
                                }
                            }
                        }
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    }
                    .refreshable { await load(clear: false) }
                    .searchable(text: $find, prompt: L("Find in the log", "Im Log suchen"))
                    .safeAreaInset(edge: .bottom) {
                        VStack(spacing: 4) {
                        if let saved = log.savedAt {
                            Label(L("Saved copy from ", "Gespeicherte Kopie vom ") + saved.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)),
                                  systemImage: "internaldrive").font(.footnote).foregroundStyle(Color.warningText)
                        }
                        if let at = view.errorAt {
                            HStack(spacing: 16) {
                                Button(L("Jump to the error", "Zum Fehler springen")) {
                                    // Clearing the search goes back to the excerpt: its own line number then.
                                    let line = showAll ? at : (log.errorAt ?? at)
                                    find = ""
                                    withAnimation(reduceMotion ? nil : .default) { scroller.scrollTo(line, anchor: .center) }
                                }
                                ShareLink(item: FailureHint.shareText(project: project.shownName, platform: project.provider.rawValue,
                                                                      lines: log.lines, errorAt: log.errorAt, german: appIsGerman)) {
                                    Text(L("Share the error", "Fehler teilen"))
                                }
                            }
                            .font(.footnote)
                        }
                        if log.full.count > log.lines.joined(separator: "\n").count {
                            Toggle(L("Whole log", "Ganzes Log"), isOn: $showAll).toggleStyle(.button).font(.footnote)
                        }
                        Text(showAll || !find.isEmpty ? L("The whole log (at most the last 60,000 characters). Secrets are masked as well as known, check before sharing.",
                                         "Das ganze Log (höchstens die letzten 60.000 Zeichen). Geheimnisse sind so gut wie möglich maskiert, vor dem Teilen prüfen.")
                             : log.errorAt != nil ? L("From shortly before the first error line. Secrets are masked as well as known, check before sharing.",
                                                    "Ab kurz vor der ersten Fehlerzeile. Geheimnisse sind so gut wie möglich maskiert, vor dem Teilen prüfen.")
                                                  : L("The last 60 lines. Secrets are masked as well as known, check before sharing.",
                                                      "Die letzten 60 Zeilen. Geheimnisse sind so gut wie möglich maskiert, vor dem Teilen prüfen."))
                            .font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(8).frame(maxWidth: .infinity).background(.bar)
                    }
                    }
                }
            } else { ProgressView().accessibilityLabel(L("Loading log", "Log wird geladen")) }
        }
        .navigationTitle(L("Build log", "Build-Log"))
        .toolbar {
            if running {
                ToolbarItem(placement: .topBarTrailing) {
                    Toggle(isOn: $following) { Label(L("Follow", "Folgen"), systemImage: "dot.radiowaves.left.and.right") }.toggleStyle(.button)
                }
            }
        }
        .task(id: following) {
            while following && running && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                if following && running && !Task.isCancelled { await load(clear: false) }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let full = log?.full, !full.isEmpty {
                Button {
                    // Only on this device, gone after ten minutes: a log is no thing for Universal Clipboard.
                    UIPasteboard.general.setItems([[UTType.plainText.identifier: full]],
                                                  options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                    copied = true
                } label: { Label(copied ? L("Copied", "Kopiert") : L("Copy", "Kopieren"), systemImage: copied ? "checkmark" : "doc.on.doc") }
                // The masked text only, like Copy (IDEEN-12 C50).
                ShareLink(item: full) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel(L("Share the masked log", "Maskiertes Log teilen"))
            }
        }
        // "Copied" is said once and goes back to "Copy" (IDEEN-12 C44).
        .task(id: copied) {
            guard copied else { return }
            AccessibilityNotification.Announcement(L("Copied, clears in 10 minutes", "Kopiert, wird in 10 Minuten gelöscht")).post()
            try? await Task.sleep(for: .seconds(3))
            copied = false
        }
        .task { await load() }
        // The demo tour ticks its second step once a build log was open.
        .onAppear { if store.demo { UserDefaults.standard.set(true, forKey: DemoTour.logKey) } }
    }
}

extension PhoneStore {
    /// The state as text, for a chat or a ticket.
    var shareText: String {
        var lines = [L("Deploy Center: \(plural(waitingPRs, ("PR", "PR"), ("PRs", "PRs"))) waiting in \(plural(waiting.count, ("project", "Projekt"), ("projects", "Projekten")))",
                       "Deploy Center: \(plural(waitingPRs, ("PR", "PR"), ("PRs", "PRs"))) \(waitingPRs == 1 ? "wartet" : "warten") in \(plural(waiting.count, ("project", "Projekt"), ("projects", "Projekten")))")]
        for p in projects where p.group != .live { lines.append("• \(p.shownName) (\(p.provider.rawValue)): \(p.stateText)") }
        if demo { lines.append(L("(demo data)", "(Demodaten)")) }
        return lines.joined(separator: "\n")
    }
}

/// A commit, short, selectable, with "Copy" in its context menu.
struct ShaRow: View {
    let label: String
    let sha: String
    var body: some View {
        LabeledContent(label) {
            Text(String(sha.prefix(7))).font(.body.monospaced()).textSelection(.enabled)
        }
        .contextMenu {
            Button { UIPasteboard.general.string = sha } label: { Label(L("Copy", "Kopieren"), systemImage: "doc.on.doc") }
        }
        .accessibilityAction(named: L("Copy", "Kopieren")) { UIPasteboard.general.string = sha }
    }
}

/// "Likely cause" above a failed build's log; a documented one links to the troubleshooting guide.
struct HintCard: View {
    let hint: FailureHint.Hint
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(L("Possible cause", "Mögliche Ursache"), systemImage: "lightbulb").font(.subheadline.bold())
            Text(hint.text(german: appIsGerman)).font(.callout).fixedSize(horizontal: false, vertical: true)
            if let u = FailureHint.url(for: hint, german: appIsGerman) {
                Button(L("Open the troubleshooting guide", "Fehlerhilfe öffnen")) { openURL(u) }.font(.callout)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        .padding([.horizontal, .top])
        .accessibilityElement(children: .contain)
    }
}
