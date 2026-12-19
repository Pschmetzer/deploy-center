// Recent deploys of a project and the commit row (the build log is in BuildLogView.swift).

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
