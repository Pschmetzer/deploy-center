// Deploy Center — Claude Code cloud sessions: which ones finished, wait or seem stuck (`deploys sessions --json`).
// GitHub is the signal (lib/sessions.sh): a merged pull request means a session is done and a slot is free.
// Read only: nothing here pushes, merges or closes anything.

import SwiftUI
import AppKit

struct SessionsReport: Decodable, Equatable {
    struct Settings: Decodable, Equatable { let prefix: String; let wait: Int; let idle: Int; let hours: Int; var orphan: Int? = nil }
    struct Summary: Decodable, Equatable {
        let merged: Int; let mergedLastHour: Int; let open: Int; let waiting: Int; let stuck: Int; let closed: Int
        /// Branches without any pull request and without a commit for `orphan` hours; running sessions no Claude Code session on this Mac has checked out.
        var orphaned: Int? = nil; var cloudOnly: Int? = nil
    }
    struct RepoError: Decodable, Equatable { let repo: String; let error: String }
    struct Row: Decodable, Equatable, Identifiable {
        let repo: String; let branch: String; let state: String; let title: String?
        let pr: Int?; let url: String?; let session: String?
        let began: String?; let ended: String?; let minutes: Int?; let idleMinutes: Int?
        /// A Claude Code session on this Mac has the branch checked out; the newest commit, change or end.
        var local: Bool? = nil; var lastActivity: String? = nil
        var id: String { repo + "#" + branch }
    }
    let settings: Settings; let repos: [String]; let errors: [RepoError]; let summary: Summary; let sessions: [Row]
}

/// Pure: which rows are news since the keys already seen. A key is "repo#branch:state", so every state is told once.
enum SessionsNews {
    static func key(_ r: SessionsReport.Row) -> String { r.id + ":" + r.state }
    static let told: Set<String> = ["merged", "closed", "waiting", "stuck", "orphaned"]
    static func fresh(_ rows: [SessionsReport.Row], seen: Set<String>) -> [SessionsReport.Row] {
        rows.filter { told.contains($0.state) && !seen.contains(key($0)) }
    }
    /// Repos read for the first time (or again after a removal): their rows only fill the memory, nothing is told. A repo that
    /// failed this time was not read, so it stays unread. `read`: the repos read before; the result is the new list, which drops
    /// repos no longer watched, so "Undo" after a removal counts as a first read too.
    static func firstReads(repos: [String], read: Set<String>, failed: Set<String>) -> (unread: Set<String>, read: Set<String>) {
        let unread = Set(repos).subtracting(read).subtracting(failed)
        return (unread, read.intersection(repos).union(unread))
    }
    /// The keys to remember. Pruned to the rows still in the window only when every repo was read: a repo that
    /// failed this time has no rows in `live`, and forgetting its keys would tell them as news next time.
    static func kept(seen: Set<String>, live: Set<String>, complete: Bool) -> Set<String> {
        complete ? seen.intersection(live) : seen
    }
    /// The keys of `news` that count as told after this look. While notes are held back, only the "waiting" and
    /// "stuck" rows of muted repos do (unmuting would bring them all at once); the others come with a later look.
    static func remembered(_ news: [SessionsReport.Row], held: Bool, muted: [String]) -> [String] {
        news.filter { !held || (muted.contains($0.repo) && ["waiting", "stuck"].contains($0.state)) }.map(key)
    }
    /// "2 warten", "1 hängt": the count words, singular and plural.
    static func waitingText(_ n: Int) -> String {
        n == 1 ? L("\(n) waiting", "\(n) wartet") : L("\(n) waiting", "\(n) warten")
    }
    static func stuckText(_ n: Int) -> String {
        n == 1 ? L("\(n) stuck", "\(n) hängt") : L("\(n) stuck", "\(n) hängen")
    }
    /// Whether a row is in the filter a header chip stands for (nil = all); "open" counts pushed too, like the summary.
    static func shown(_ r: SessionsReport.Row, filter: String?) -> Bool {
        switch filter {
        case nil: return true
        case "open": return r.state == "open" || r.state == "pushed"
        default: return r.state == filter
        }
    }
    /// The notifications for the news: finished ones as one note ("3 sessions done"), the others one each.
    static func notes(_ news: [SessionsReport.Row], hold: Int) -> [(id: String, title: String, body: String)] {
        var out: [(id: String, title: String, body: String)] = []
        let done = news.filter { $0.state == "merged" || $0.state == "closed" }
        if !done.isEmpty {
            let names = done.prefix(4).map { Demo.mask($0.title ?? $0.branch) }.joined(separator: " · ")
            let n = done.count
            out.append(("sessions-done-\(Int(Date().timeIntervalSince1970))",
                        n == 1 ? L("Cloud session done: room for a new one", "Cloud-Sitzung fertig: Platz für eine neue")
                               : L("\(n) cloud sessions done: room for \(n) new ones", "\(n) Cloud-Sitzungen fertig: Platz für \(n) neue"),
                        names))
        }
        for r in news where r.state == "waiting" {
            out.append(("sessions-" + key(r), L("Pull request waits: #\(r.pr ?? 0)", "Pull Request wartet: #\(r.pr ?? 0)"), Demo.mask(r.title ?? r.branch)))
        }
        for r in news where r.state == "orphaned" {
            out.append(("sessions-" + key(r), L("Branch without a pull request, no commit for a long time", "Branch ohne Pull Request, lange kein Commit"),
                        Demo.mask(r.title ?? r.branch)))
        }
        for r in news where r.state == "stuck" {
            out.append(("sessions-" + key(r), L("Session seems stuck for \(r.idleMinutes ?? hold) min", "Sitzung hängt seit \(r.idleMinutes ?? hold) Min."),
                        (r.pr.map { "#\($0) " } ?? "") + Demo.mask(r.title ?? r.branch)))
        }
        return out
    }
}

/// Polls `deploys sessions --json` once a minute while the app runs and tells news as Mac notifications.
/// The first answer after a start only fills the memory, so a restart does not repeat old news.
@MainActor final class SessionsWatch: ObservableObject {
    static let shared = SessionsWatch()
    @Published private(set) var report: SessionsReport?
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    @Published private(set) var checkedAt: Date?
    /// What sessions checked per pull request (`deploys worklog list --json`): shown next to the pull request, never a gate.
    @Published private(set) var worklogs: [WorklogSummary] = []
    private var timer: Timer?
    private let seenKey = "sessionsSeen"
    /// The repos whose rows were read before: a repo not in this list is read silently the first time.
    private let readKey = "sessionsReadRepos"

    /// The menu bar line: "Cloud sessions: 2 done, 1 waiting" when something is there.
    var menuTitle: String {
        guard let s = report?.summary else { return L("Cloud Sessions …", "Cloud-Sitzungen …") }
        var parts: [String] = []
        if s.mergedLastHour > 0 { parts.append(L("\(s.mergedLastHour) done", "\(s.mergedLastHour) fertig")) }
        if s.waiting > 0 { parts.append(SessionsNews.waitingText(s.waiting)) }
        if s.stuck > 0 { parts.append(SessionsNews.stuckText(s.stuck)) }
        return parts.isEmpty ? L("Cloud Sessions …", "Cloud-Sitzungen …") : L("Cloud sessions: ", "Cloud-Sitzungen: ") + parts.joined(separator: ", ")
    }

    func start() {
        guard timer == nil else { return }
        Task { await refresh() }
        // Every minute, less often on battery in the background or under load (PollPace), not while the screens
        // sleep, and only as often as the lists while GitHub's budget is low. The window asks at once.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in
                let w = SessionsWatch.shared
                let low = Store.current?.githubBudget.map { $0.limit > 0 && Double($0.remaining) < Double($0.limit) * 0.1 } ?? false
                let every = low ? Double(Store.current?.effectiveRefreshMinutes ?? 15) * 60 : 60
                guard !PollPace.screensAsleep, !RefreshPause.active, PollPace.due(last: w.lastPoll, every: every, factor: PollPace.now) else { return }
                await w.refresh()
            }
        }
        timer?.tolerance = 6
    }
    private var lastPoll: Date?
    private var rerun = false

    func refresh() async {
        // A refresh asked for while one runs (after add/remove) runs again once that one ends, not dropped.
        guard !loading else { rerun = true; return }
        loading = true; defer { loading = false }
        repeat {
            rerun = false
            lastPoll = Date()
            do {
                let r = try await Tool.json(["sessions", "--json"], as: SessionsReport.self, timeout: 45, background: true)
                report = r; error = nil; checkedAt = Date()
                tell(r)
                // A file on this Mac: no GitHub call. An older CLI without `worklog` leaves the list empty.
                worklogs = WorklogText.parse(try? await Tool.run(["worklog", "list", "--json"], timeout: 20, background: true))
            } catch {
                self.error = (error as? ToolError)?.message ?? error.localizedDescription
            }
        } while rerun
    }

    private func tell(_ r: SessionsReport) {
        let d = UserDefaults.standard
        let first = d.object(forKey: seenKey) == nil
        var seen = Set(d.stringArray(forKey: seenKey) ?? [])
        // Repos not read before only fill the memory. Without a list yet (an older version) every watched repo counts as read.
        let stored = d.object(forKey: readKey) == nil ? (first ? Set<String>() : Set(r.repos)) : Set(d.stringArray(forKey: readKey) ?? [])
        let reads = SessionsNews.firstReads(repos: r.repos, read: stored, failed: Set(r.errors.map(\.repo)))
        d.set(Array(reads.read), forKey: readKey)
        let quiet = r.sessions.filter { reads.unread.contains($0.repo) }
        let news = SessionsNews.fresh(r.sessions.filter { !reads.unread.contains($0.repo) }, seen: seen)
        guard !news.isEmpty || first || !quiet.isEmpty else { return }
        let tells = !first && d.object(forKey: PrefKeys.sessionNotifications) as? Bool ?? true
        let held = tells && Notify.held(d)
        if tells && !held {
            for n in SessionsNews.notes(news, hold: r.settings.idle) { Notify.remind(n.title, n.body, id: n.id) }
        }
        seen.formUnion(SessionsNews.remembered(news, held: held, muted: SessionMute.all(d)))
        seen.formUnion(quiet.filter { SessionsNews.told.contains($0.state) }.map(SessionsNews.key))
        // Only keys of rows still in the window are kept, so the memory does not grow without end.
        let live = Set(r.sessions.map(SessionsNews.key))
        d.set(Array(SessionsNews.kept(seen: seen, live: live, complete: r.errors.isEmpty)), forKey: seenKey)
    }

    /// `deploys sessions add|remove <owner/name>`, then a fresh look.
    @discardableResult func change(_ verb: String, _ repo: String) async -> Bool {
        do { _ = try await Tool.run(["sessions", verb, repo], timeout: 15) } catch {
            self.error = (error as? ToolError)?.message ?? error.localizedDescription; return false
        }
        await refresh()
        return true
    }
}

struct SessionsView: View {
    @ObservedObject var watch = SessionsWatch.shared
    @State private var newRepo = ""
    @AppStorage(PrefKeys.sessionNotifications) private var notify = true
    @State private var filter: String?
    @State private var removed: String?
    /// Read so names redraw at once when demo mode is switched (⇧⌘D).
    @AppStorage("demoMode") private var demoMode = false

    /// An error of the script for the screen: names replaced in demo mode (the text itself stays readable).
    private func shown(_ error: String) -> String {
        let names = Demo.words(of: Store.current?.allItems ?? []).union(Demo.words(repos: watch.report?.repos ?? []))
        return Demo.scrub(LogTools.maskSecrets(error), words: names, demo: demoMode)
    }

    /// What to do about an error: the command for a missing GitHub login, else the matching help page.
    static func hint(for error: String) -> String? {
        let m = error.lowercased()
        return ["gh auth", "not logged in", "http 401", "bad credentials"].contains { m.contains($0) }
            ? L("Log in once in Terminal: gh auth login", "Einmal im Terminal anmelden: gh auth login") : nil
    }

    @ViewBuilder private func remedy(_ error: String) -> some View {
        HStack(spacing: 8) {
            if let h = Self.hint(for: error) { Text(h).foregroundStyle(.secondary).textSelection(.enabled) }
            if let u = ErrorHelp.url(for: error) { Link(L("Help", "Hilfe"), destination: u) }
        }
        .font(.caption)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let e = watch.error {
                Text(shown(e)).foregroundStyle(Color.dangerText).font(.callout).textSelection(.enabled)
                remedy(e)
            }
            if let r = watch.report {
                ForEach(r.errors, id: \.repo) { e in
                    Text(L("\(Demo.mask(e.repo)): not read – \(shown(e.error))", "\(Demo.mask(e.repo)): nicht gelesen – \(shown(e.error))")).foregroundStyle(Color.warningText).font(.callout)
                }
                // One hint for all repos: they mostly fail for the same reason.
                if let first = r.errors.first { remedy(first.error) }
                if r.sessions.isEmpty {
                    Text(r.repos.isEmpty ? L("No repo is watched yet. Add one below (owner/name).", "Noch kein Repo beobachtet. Unten eines hinzufügen (owner/name).")
                                         : L("No session branch or pull request in the last \(r.settings.hours) h.", "Kein Session-Branch und kein Pull Request in den letzten \(r.settings.hours) Std."))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
                } else {
                    let rows = r.sessions.filter { SessionsNews.shown($0, filter: filter) }
                    if rows.isEmpty {
                        VStack(spacing: 6) {
                            Text(L("Nothing matches this filter.", "Kein Treffer mit diesem Filter.")).foregroundStyle(.secondary)
                            Button(L("Show all", "Alle zeigen")) { filter = nil }
                        }.frame(maxWidth: .infinity, minHeight: 80)
                    } else {
                        List(rows) { SessionRow(row: $0, multiRepo: r.repos.count > 1, worklog: WorklogText.match(watch.worklogs, repo: $0.repo, pr: $0.pr, branch: $0.branch)) }.listStyle(.inset(alternatesRowBackgrounds: true))
                    }
                }
                footer(r)
            } else if watch.loading {
                ProgressView().accessibilityLabel(L("Loading", "Lädt")).frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .padding(14)
        .frame(minWidth: 560, minHeight: 360)
        .task { SessionsWatch.shared.start(); await watch.refresh() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            if let s = watch.report?.summary {
                Text(L("\(s.mergedLastHour) done in the last hour", "\(s.mergedLastHour) fertig in der letzten Stunde")).font(.headline)
                badge("waiting", s.waiting, SessionsNews.waitingText(s.waiting), .orange)
                badge("stuck", s.stuck, SessionsNews.stuckText(s.stuck), .red)
                badge("open", s.open, L("\(s.open) open", "\(s.open) offen"), .blue)
                if let o = s.orphaned, o > 0 { badge("orphaned", o, L("\(o) orphaned", "\(o) verwaist"), .purple) }
                if let c = s.cloudOnly, c > 0 {
                    Text(L("\(c) only in the cloud", "\(c) nur in der Cloud")).font(.caption).foregroundStyle(.secondary)
                        .help(L("Running sessions whose branch no Claude Code session on this Mac has checked out", "Laufende Sitzungen, deren Branch keine Claude-Code-Sitzung auf diesem Mac ausgecheckt hat"))
                }
            } else { Text(L("Cloud sessions", "Cloud-Sitzungen")).font(.headline) }
            Spacer()
            if let at = watch.checkedAt { Text(L("As of ", "Stand ") + uiTime(at)).foregroundStyle(.secondary).font(.caption) }
            Button { Task { await watch.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                .disabled(watch.loading).help(L("Check now", "Jetzt prüfen")).accessibilityLabel(L("Check now", "Jetzt prüfen"))
        }
    }

    private func badge(_ state: String, _ n: Int, _ text: String, _ color: Color) -> some View {
        let on = filter == state
        return Button { filter = on ? nil : state } label: {
            Text(text).font(.callout).padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(color.opacity(on ? 0.4 : (n > 0 ? 0.18 : 0.06)))).foregroundStyle(n > 0 ? color : .secondary)
        }
        .buttonStyle(.plain)
        .help(on ? L("Show all", "Alle zeigen") : L("Show only these", "Nur diese zeigen"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func footer(_ r: SessionsReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                ForEach(r.repos, id: \.self) { repo in
                    HStack(spacing: 4) {
                        Text(Demo.mask(repo))
                        Button { stopWatching(repo) } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).help(L("Stop watching", "Nicht mehr beobachten"))
                            .accessibilityLabel(L("Stop watching \(Demo.mask(repo))", "\(Demo.mask(repo)) nicht mehr beobachten"))
                    }
                    .font(.caption).padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(.quaternary))
                    .contextMenu { Button(L("Stop watching", "Nicht mehr beobachten")) { stopWatching(repo) } }
                }
                TextField(L("owner/name", "owner/name"), text: $newRepo).textFieldStyle(.roundedBorder).frame(maxWidth: 200)
                    .onSubmit(add)
                Button(L("Watch", "Beobachten"), action: add).disabled(!valid)
            }
            if let repo = removed {
                HStack {
                    Text(L("Stopped watching \(Demo.mask(repo)).", "\(Demo.mask(repo)) wird nicht mehr beobachtet.")).font(.caption)
                    Button(L("Undo", "Rückgängig")) {
                        removed = nil
                        Task { await watch.change("add", repo) }
                    }.buttonStyle(.link).font(.caption)
                }
            }
            HStack {
                Toggle(L("Notify me", "Mitteilungen"), isOn: $notify)
                Text(L("Branches \(r.settings.prefix.isEmpty ? "(all)" : r.settings.prefix) · waits after \(r.settings.wait) min · stuck after \(r.settings.idle) min · deploys sessions set …",
                       "Branches \(r.settings.prefix.isEmpty ? "(alle)" : r.settings.prefix) · wartet nach \(r.settings.wait) Min. · hängt nach \(r.settings.idle) Min. · deploys sessions set …"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(Self.windowNote(hours: r.settings.hours)).font(.caption).foregroundStyle(.secondary)
            if let o = r.settings.orphan {
                Text(L("Orphaned: a branch that never had a pull request and has no commit for \(o) h, also when older (deploys sessions set orphan <h>).",
                       "Verwaist: ein Branch, der nie einen Pull Request hatte und seit \(o) Std. keinen Commit, auch wenn älter (deploys sessions set orphan <h>)."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// What the list leaves out: everything older than the time window.
    static func windowNote(hours: Int) -> String {
        L("Shown: the last \(hours) h; older sessions are hidden.", "Gezeigt: die letzten \(hours) Std.; ältere Sitzungen sind ausgeblendet.")
    }

    private var valid: Bool { newRepo.range(of: "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", options: .regularExpression) != nil }
    private func stopWatching(_ repo: String) {
        Task { if await watch.change("remove", repo) { removed = repo } }
    }
    private func add() {
        guard valid else { return }
        let r = newRepo; newRepo = ""
        Task { await watch.change("add", r) }
    }
}

struct SessionRow: View {
    let row: SessionsReport.Row
    let multiRepo: Bool
    var worklog: WorklogSummary? = nil
    @AppStorage("demoMode") private var demoMode = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 18).help(stateText)
            VStack(alignment: .leading, spacing: 2) {
                Text(Demo.mask(row.title ?? row.branch)).lineLimit(1).id(demoMode)
                Text((multiRepo ? Demo.mask(row.repo) + " · " : "") + Demo.mask(row.branch) + " · " + stateText + detail)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                // The worklog of the pull request: what was checked, and a quiet note when no "type check green" entry is there.
                if row.pr != nil, let w = worklogText {
                    Text(w).font(.caption2).foregroundStyle(.secondary).lineLimit(1).help(Demo.mask(WorklogText.help(worklog)))
                }
            }
            Spacer()
            if let s = row.session, let u = URL(string: s) {
                Button { SafeLink.open(u) } label: { Image(systemName: "sparkles") }
                    .buttonStyle(.borderless).help(L("Open the Claude session", "Claude-Session öffnen"))
                    .accessibilityLabel(L("Open the Claude session of \(Demo.mask(row.title ?? row.branch))", "Claude-Session von \(Demo.mask(row.title ?? row.branch)) öffnen"))
            }
            // Cloud sessions take no message from here: the follow-up is copied and pasted in the session.
            if row.state == "stuck" || row.state == "waiting" || row.state == "orphaned" {
                CopyButton(title: L("Copy follow-up", "Nachfrage kopieren")) { SessionRow.followUp(row) }.buttonStyle(.borderless).font(.caption)
            }
            if let s = row.url, let u = URL(string: s), let n = row.pr {
                Button("#\(n)") { SafeLink.open(u) }.buttonStyle(.borderless).help(L("Open the pull request", "Pull Request öffnen"))
                    .accessibilityLabel(L("Open pull request \(n) of \(Demo.mask(row.title ?? row.branch))", "Pull Request \(n) von \(Demo.mask(row.title ?? row.branch)) öffnen"))
            }
        }
        .padding(.vertical, 2)
    }

    private var worklogText: String? {
        let parts = [WorklogText.line(worklog), WorklogText.hint(worklog, state: row.state)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func followUp(_ r: SessionsReport.Row) -> String {
        let what = r.pr.map { "#\($0)" } ?? Demo.mask(r.branch)
        return r.pr != nil
            ? L("Pull request \(what) is not merged yet. Find what blocks it, fix it, merge the base into the branch if it is behind, and push.",
                "Pull Request \(what) ist noch nicht gemergt. Finde heraus, was ihn blockiert, behebe es, merge die Basis in den Branch, falls er zurückliegt, und pushe.")
            : L("Branch \(what) is pushed but has no pull request. Finish the work and open one.",
                "Der Branch \(what) ist gepusht, hat aber keinen Pull Request. Schließe die Arbeit ab und öffne einen.")
    }

    private var stateText: String {
        switch row.state {
        case "merged":
            // PR → merged → live, when the repo has a project here.
            switch SessionLinks.isLive(pr: row.pr, repo: row.repo, items: Store.current?.allItems ?? []) {
            case true?: return L("merged → live", "gemergt → live")
            case false?: return L("merged, not live yet", "gemergt, noch nicht live")
            case nil: return L("merged", "gemergt")
            }
        case "closed": return L("closed", "geschlossen")
        case "waiting": return L("pull request waits", "Pull Request wartet")
        case "stuck": return L("stuck", "hängt")
        case "pushed": return L("pushed, no pull request", "gepusht, kein Pull Request")
        case "orphaned": return L("orphaned: no pull request, no commit for a long time", "verwaist: kein Pull Request, lange kein Commit")
        default: return L("open", "offen")
        }
    }
    private var detail: String {
        var s = ""
        if let m = row.minutes { s += L(" · \(m) min since the first commit", " · \(m) Min. seit dem ersten Commit") }
        if let q = row.idleMinutes, row.state != "open" {
            s += q >= 2880 ? L(" · quiet \(q / 1440) days", " · still seit \(q / 1440) Tagen") : L(" · quiet \(q) min", " · still seit \(q) Min.")
        }
        if row.local == true { s += L(" · on this Mac", " · auf diesem Mac") }
        return s
    }
    private var icon: String {
        switch row.state {
        case "merged": return "checkmark.circle.fill"
        case "closed": return "xmark.circle"
        case "waiting": return "hourglass"
        case "stuck": return "exclamationmark.triangle.fill"
        case "orphaned": return "questionmark.circle"
        default: return "arrow.triangle.branch"
        }
    }
    private var color: Color {
        switch row.state {
        case "merged": return Color.good
        case "waiting": return .orange
        case "stuck": return .red
        case "orphaned": return .purple
        case "closed": return .secondary
        default: return .blue
        }
    }
}

extension SessionControlText {
    /// How long a permission question or a wait goes unannounced: now, 1, 5 or 15 minutes. The defaults are what the
    /// notifications always used; quiet hours and muting still apply on top.
    static let delayChoices = [0, 1, 5, 15]
    static let askDelayKey = "sessionControlAskDelayMin", askDelayDefault = 5
    static let longWaitDelayKey = "sessionControlLongWaitDelayMin", longWaitDelayDefault = 15
    /// The saved choice, or the default for a missing or foreign value.
    static func delay(_ d: UserDefaults, key: String, fallback: Int) -> Int {
        guard let v = d.object(forKey: key) as? Int, delayChoices.contains(v) else { return fallback }
        return v
    }
    static func delayLabel(_ m: Int) -> String {
        m == 0 ? L("right away", "sofort") : L("\(m) min", "\(m) Min.")
    }
}
