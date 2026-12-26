// Deploy Center — your open pull requests in every repo, kept free of merge conflicts and merged (`deploys prs`,
// lib/prs.sh and lib/prsfix.sh). The menu shows one line ("PRs: 2 conflicts, 1 resolving, 3 merged today"), a Mac
// notification goes out once per repo#pr:headOid, and Settings turn the automatic parts on (both off by default).
// Every field is optional, so the output of an older script still decodes.

import SwiftUI
import AppKit

struct PRsReport: Decodable, Equatable {
    struct Settings: Decodable, Equatable {
        let autoResolve: Bool?; let autoMerge: Bool?; let perRun: Int?; let perDay: Int?
        var mergeWithoutChecks: Bool? = nil; var ignoreChecks: Bool? = nil; var readyDrafts: Bool? = nil; var mergesPerRun: Int? = nil
        /// Conflicts this Mac cannot resolve go to a Claude Code routine (`deploys prs set cloudResolve`, newer scripts).
        var cloudResolve: Bool? = nil
        /// The Claude model for conflicts (`deploys prs set model`); empty = the default (sonnet).
        var model: String? = nil
        /// Titles or branches matching it are tried only when nothing else is left (`deploys prs set last`).
        var last: String? = nil
    }
    struct Summary: Decodable, Equatable {
        let open: Int?; let conflicts: Int?; let unknown: Int?; let ready: Int?; let red: Int?; let behind: Int?
        let resolving: Int?; let mergedToday: Int?; let resolvedToday: Int?; let failedToday: Int?
    }
    struct Row: Decodable, Equatable, Identifiable {
        let repo: String; let pr: Int; let title: String?; let url: String?; let state: String?; let why: String?; let key: String?
        /// Why the last automatic pass left it out (newer scripts).
        var skip: String? = nil
        var id: String { key ?? "\(repo)#\(pr)" }
    }
    struct Event: Decodable, Equatable {
        let at: Int?; let kind: String?; let repo: String?; let pr: Int?; let key: String?; let title: String?; let result: String?; let detail: String?
    }
    struct Failure: Decodable, Equatable { let error: String? }
    /// The account the Claude CLI is signed in to (conflicts and fixes run with it) and whether it is at its limit.
    struct Claude: Decodable, Equatable {
        struct Window: Decodable, Equatable { let utilization: Double?; let resetsAt: Double?; let status: String? }
        struct Limit: Decodable, Equatable {
            let status: String?; let resetsAt: Double?; let rateLimitType: String?; let overageStatus: String?
            let unifiedWindows: [String: Window]?
        }
        let email: String?; let plan: String?; let signedIn: Bool?; let down: Bool?; let why: String?
        let checkedAt: Double?; let limit: Limit?
    }
    let claude: Claude?
    /// Required checks that never run (GitHub Actions off): every merge into that base is refused until they go.
    struct DeadCheck: Decodable, Equatable, Identifiable { let repo: String; let base: String; let checks: [String]; var id: String { repo + " " + base } }
    var deadChecks: [DeadCheck]? = nil
    let settings: Settings?; let schedule: Bool?; let summary: Summary?
    let conflicts: [Row]?; let events: [Event]?; let errors: [Failure]?
    /// Every open pull request of yours, with its state.
    var prs: [Row]? = nil
    /// What the last automatic pass did: `error` = GitHub not read, `brake` = the Mac was busy, `off` = switched off (newer scripts).
    struct LastRun: Decodable, Equatable {
        let at: Double?; let error: String?; let brake: String?; var off: Bool? = nil; var dry: Bool? = nil
    }
    var lastRun: LastRun? = nil
}

/// Pure: why the last automatic pass did nothing, or nil when it ran (or there is nothing to say).
enum PRsLastRun {
    static func line(_ r: PRsReport, now: Date = Date()) -> (text: String, failed: Bool)? {
        guard let l = r.lastRun else { return nil }
        let first: (String) -> String = { String($0.split(separator: "\n", omittingEmptySubsequences: true).first ?? "") }
        let when = l.at.map { Row.ago(Date(timeIntervalSince1970: $0)) } ?? ""
        let suffix = when.isEmpty ? "" : " (\(when))"
        if let e = l.error, !e.isEmpty {
            return (L("Last automatic pass: GitHub could not be read – nothing was merged\(suffix). \(first(e)) Next: check the GitHub login (deploys prs).",
                      "Letzter automatischer Durchlauf: GitHub ließ sich nicht lesen – nichts wurde gemergt\(suffix). \(first(e)) Nächster Schritt: GitHub-Anmeldung prüfen (deploys prs)."), true)
        }
        if let b = l.brake, !b.isEmpty {
            return (L("Last automatic pass skipped, the Mac was busy\(suffix): \(first(b)). It tries again at the next pass.",
                      "Letzter automatischer Durchlauf übersprungen, der Mac war ausgelastet\(suffix): \(first(b)). Der nächste Durchlauf versucht es erneut."), false)
        }
        return nil
    }
}

/// Pure: the notifications not yet sent. One per repo#pr:headOid for a conflict, one per event (merged, failed).
enum PRsNews {
    static func notes(_ r: PRsReport, seen: Set<String>) -> [(id: String, title: String, body: String)] {
        var out: [(id: String, title: String, body: String)] = []
        for c in r.conflicts ?? [] where !seen.contains("conflict:" + c.id) {
            out.append(("conflict:" + c.id, L("Merge conflict: \(Demo.mask(c.repo))#\(c.pr)", "Merge-Konflikt: \(Demo.mask(c.repo))#\(c.pr)"), Demo.mask(c.title ?? "")))
        }
        for e in r.events ?? [] {
            guard let key = e.key, let kind = e.kind, let result = e.result, result != "would" else { continue }
            let id = kind + ":" + result + ":" + key
            guard !seen.contains(id) else { continue }
            let name = "\(Demo.mask(e.repo ?? ""))#\(e.pr ?? 0)"
            let title: String
            switch (kind, result) {
            case ("merge", "merged"): title = L("Merged: \(name)", "Gemergt: \(name)")
            case (_, "pushed"): title = L("Conflict resolved: \(name)", "Konflikt gelöst: \(name)")
            case (_, "failed"): title = L("Could not finish \(name)", "\(name) nicht geschafft")
            default: continue
            }
            out.append((id, title, Demo.mask(e.detail ?? e.title ?? "")))
        }
        return out
    }

    /// From three new notes on one Mac notification, not a burst: [(ids it covers, title, body)].
    static func grouped(_ news: [(id: String, title: String, body: String)], limit: Int = 3) -> [(ids: [String], title: String, body: String)] {
        guard news.count >= limit else { return news.map { ([$0.id], $0.title, $0.body) } }
        let conflicts = news.filter { $0.id.hasPrefix("conflict:") }.count
        let merged = news.filter { $0.id.hasPrefix("merge:merged:") }.count
        var parts: [String] = []
        if conflicts > 0 { parts.append(conflicts == 1 ? L("1 conflict", "1 Konflikt") : L("\(conflicts) conflicts", "\(conflicts) Konflikte")) }
        if merged > 0 { parts.append(L("\(merged) merged", "\(merged) gemergt")) }
        let other = news.count - conflicts - merged
        if other > 0 { parts.append(L("\(other) other", "\(other) weitere")) }
        return [(news.map(\.id), L("\(news.count) pull request updates", "\(news.count) Pull-Request-Neuigkeiten"), parts.joined(separator: ", "))]
    }

    /// The memory of what was told, oldest first, newest 600 kept (a Set would drop a random half).
    static func remember(_ old: [String], _ new: [String], cap: Int = 600) -> [String] {
        var out = old
        for id in new where !out.contains(id) { out.append(id) }
        return Array(out.suffix(cap))
    }

    /// "PRs: 2 conflicts, 1 resolving, 3 merged today", or nil when there is nothing to say.
    static func line(_ r: PRsReport) -> String? {
        guard let s = r.summary else { return nil }
        var parts: [String] = []
        if let n = s.conflicts, n > 0 { parts.append(n == 1 ? L("1 conflict", "1 Konflikt") : L("\(n) conflicts", "\(n) Konflikte")) }
        if let n = s.resolving, n > 0 { parts.append(L("\(n) resolving", "\(n) \(n == 1 ? "wird" : "werden") gelöst")) }
        if let n = s.ready, n > 0 { parts.append(L("\(n) ready to merge", "\(n) bereit zum Mergen")) }
        if let n = s.mergedToday, n > 0 { parts.append(L("\(n) merged today", "\(n) heute gemergt")) }
        if let n = s.failedToday, n > 0 { parts.append(L("\(n) failed", "\(n) fehlgeschlagen")) }
        return parts.isEmpty ? nil : "PRs: " + parts.joined(separator: ", ")
    }
}

/// Polls `deploys prs --json` every 5 minutes while the app runs (less often per PollPace). The first answer after a start only fills the memory.
@MainActor final class PRsWatch: ObservableObject {
    static let shared = PRsWatch()
    @Published private(set) var report: PRsReport?
    @Published private(set) var message: String?
    /// Why the last poll failed; gone with the next one that works.
    @Published private(set) var fetchError: String?
    @Published private(set) var busy = false
    /// True while a `prs run` is under way and can be stopped.
    @Published private(set) var stoppable = false
    private var runningPass: Task<Data, Error>?
    private var timer: Timer?
    private let seenKey = "prsSeen"

    func start() {
        guard timer == nil else { return }
        Task { await refresh() }
        // Every 5 minutes, less often on battery in the background or under load (PollPace).
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            Task { @MainActor in
                let w = PRsWatch.shared
                guard !PollPace.screensAsleep, w.pollable, PollPace.due(last: w.lastPoll, every: 300, factor: PollPace.now) else { return }
                await w.refresh()
            }
        }
        timer?.tolerance = 30
    }
    private var lastPoll: Date?
    private var inFlight = false
    private var rerun = false

    func refresh() async {
        // One run at a time: the timer, the Settings page and every click ask for a refresh. One asked for while a run
        // is going is not dropped: it runs again after, so a switch flipped during a poll does not snap back.
        guard !inFlight else { rerun = true; return }
        inFlight = true; defer { inFlight = false }
        repeat {
            rerun = false
            lastPoll = Date()
            do {
                let r = try await Tool.json(["prs", "--json"], as: PRsReport.self, timeout: 60)
                report = r
                fetchError = nil
                // One repository with an error must not silence the news of all the others.
                tell(r)
            } catch {
                fetchError = (error as? ToolError)?.message ?? error.localizedDescription
            }
        } while rerun
    }

    /// Without a GitHub login `deploys prs` has nothing to ask: no polling (an unknown answer still polls).
    var pollable: Bool { Store.current?.doctor?.githubLoggedIn != false }

    private func tell(_ r: PRsReport) {
        let d = UserDefaults.standard
        let first = d.object(forKey: seenKey) == nil
        let old = d.stringArray(forKey: seenKey) ?? []
        let news = PRsNews.notes(r, seen: Set(old))
        guard !news.isEmpty || first else { return }
        let key = seenKey
        let remember: @MainActor ([String]) -> Void = { ids in
            d.set(PRsNews.remember(d.stringArray(forKey: key) ?? [], ids), forKey: key)
        }
        if !first && d.object(forKey: "prsNotifications") as? Bool ?? true {
            // Remembered only once delivered: what quiet hours or a Focus hold back comes with a later poll.
            for g in PRsNews.grouped(news) {
                Notify.remind(g.title, g.body, id: "prs-" + (g.ids.count == 1 ? g.ids[0] : "group")) { sent in if sent { remember(g.ids) } }
            }
        } else {
            remember(news.map(\.id))
        }
    }

    /// Resolving, merging and the two automatic switches change other people's repos: owner check, and the list shown first.
    private func confirmed(_ args: [String]) async -> Bool {
        if args.first == "drop-check", args.count >= 4 {
            let a = NSAlert()
            a.messageText = L("Remove the required check “\(args[3])”?", "Pflicht-Check „\(args[3])“ entfernen?")
            a.informativeText = L("It never runs (GitHub Actions is off), so GitHub refuses every merge into \(args[2]) of \(Demo.mask(args[1])). This changes the branch protection on GitHub.",
                                  "Er läuft nie (GitHub Actions ist aus), darum lehnt GitHub jeden Merge in \(args[2]) von \(Demo.mask(args[1])) ab. Das ändert den Branch-Schutz auf GitHub.")
            a.addButton(withTitle: L("Cancel", "Abbrechen")); a.addButton(withTitle: L("Remove", "Entfernen")).hasDestructiveAction = true
            return a.runModal() == .alertSecondButtonReturn
        }
        let isRun = args.first == "run"
        let switchesOn = args.first == "set" && args.count >= 3 && ["autoMerge", "autoResolve", "mergeWithoutChecks", "ignoreChecks", "readyDrafts", "cloudResolve"].contains(args[1]) && args[2] == "on"
        guard isRun || switchesOn else { return true }
        guard await OwnerCheck.confirm(isRun ? L("resolve and merge pull requests", "Pull Requests lösen und mergen")
                                             : L("let pull requests be handled automatically", "Pull Requests automatisch bearbeiten lassen")) else { return false }
        let rows = report?.conflicts ?? []
        let a = NSAlert()
        a.messageText = isRun ? L("Resolve and merge now?", "Jetzt lösen und mergen?") : L("Switch this on?", "Das einschalten?")
        let list = rows.prefix(10).map { "• \(Demo.mask($0.repo))#\($0.pr) \(Demo.mask($0.title ?? ""))" }.joined(separator: "\n")
        let ready = report?.summary?.ready ?? 0
        a.informativeText = (isRun
            ? L("These pull requests get the base merged in, and green ones are merged (never with --admin):", "In diese Pull Requests wird die Basis gemergt, grüne werden gemergt (nie mit --admin):")
            : L("From now on, without asking again: conflicts are resolved and/or green pull requests merged. Right now:", "Ab jetzt ohne Nachfrage: Konflikte werden gelöst bzw. grüne Pull Requests gemergt. Aktuell:"))
            + "\n\n" + (list.isEmpty ? "" : list + (rows.count > 10 ? "\n…" : "") + "\n")
            + L("\(ready) ready to merge", "\(ready) bereit zum Mergen")
        // The safe answer is the default (Return): merging is the second button.
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.addButton(withTitle: isRun ? L("Resolve and merge", "Lösen und mergen") : L("Switch on", "Einschalten"))
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertSecondButtonReturn
    }

    /// `deploys prs set …`, `deploys prs schedule …` or `deploys prs run --yes`: always after a click.
    func run(_ args: [String]) async {
        guard await confirmed(args) else { return }
        busy = true; defer { busy = false }
        let timeout: Double = args.first == "run" ? 3600 : 30
        let call = Task { try await Tool.run(["prs"] + args, timeout: timeout) }
        // Only the long pass can be stopped; a cancelled task ends the process tree.
        if args.first == "run" { runningPass = call; stoppable = true }
        defer { if args.first == "run" { runningPass = nil; stoppable = false } }
        do {
            let out = try await call.value
            message = String(decoding: out, as: UTF8.self).split(separator: "\n").last.map(String.init)
        } catch is CancellationError {
            message = L("Stopped. What was already merged stays merged.", "Gestoppt. Schon Gemergtes bleibt gemergt.")
        } catch {
            message = (error as? ToolError)?.message ?? error.localizedDescription
        }
        await refresh()
    }

    func stop() { runningPass?.cancel() }
}

/// One line per repo and base whose merges a required check that never runs blocks, with the button that removes it.
struct PRsDeadCheckLine: View {
    @ObservedObject var watch = PRsWatch.shared
    var body: some View {
        ForEach(watch.report?.deadChecks ?? []) { d in
            HStack(spacing: 6) {
                Label(L("Required check never runs: \(Demo.mask(d.repo)) \(d.base) – \(d.checks.joined(separator: ", "))",
                        "Pflicht-Check läuft nie: \(Demo.mask(d.repo)) \(d.base) – \(d.checks.joined(separator: ", "))"), systemImage: "exclamationmark.octagon")
                    .foregroundStyle(.orange).lineLimit(1)
                ForEach(d.checks, id: \.self) { c in
                    Button(d.checks.count == 1 ? L("Remove required check", "Pflicht-Check entfernen") : L("Remove \(c)", "\(c) entfernen")) {
                        Task { await watch.run(["drop-check", d.repo, d.base, c, "--yes"]) }
                    }.disabled(watch.busy)
                }
            }.font(.caption)
        }
    }
}

/// One line above the pull requests when the last automatic pass failed or was held back, with the reason.
struct PRsLastRunLine: View {
    @ObservedObject var watch = PRsWatch.shared
    var body: some View {
        if let r = watch.report, let l = PRsLastRun.line(r) {
            Label(l.text, systemImage: l.failed ? "exclamationmark.triangle" : "pause.circle")
                .font(.caption).foregroundStyle(l.failed ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(l.text)
        }
    }
}

/// Pure: the pull requests the last pass left out, each as "ready – not merged: <reason>".
enum PRsSkipped {
    struct Entry: Identifiable { let row: PRsReport.Row; let text: String; var id: String { row.id } }
    static func list(_ r: PRsReport) -> [Entry] {
        (r.prs ?? []).compactMap { row in
            guard let why = row.skip, !why.isEmpty else { return nil }
            let state: String
            switch row.state {
            case "ready": state = L("ready – not merged", "bereit – nicht gemergt")
            case "queued": state = L("waiting for the local check – not merged", "wartet auf den lokalen Check – nicht gemergt")
            case "conflict": state = L("conflict – not resolved", "Konflikt – nicht gelöst")
            case "behind": state = L("behind its base – not updated", "hinter der Basis – nicht aktualisiert")
            default: state = L("skipped", "übersprungen")
            }
            return Entry(row: row, text: state + ": " + why)
        }
    }
}

/// "3 pull requests skipped" next to the last-pass line; a click lists them with the reason.
struct PRsSkippedChip: View {
    @ObservedObject var watch = PRsWatch.shared
    @State private var open = false
    var body: some View {
        let skipped = watch.report.map(PRsSkipped.list) ?? []
        if !skipped.isEmpty {
            Button(skipped.count == 1 ? L("1 pull request skipped", "1 Pull Request übersprungen")
                                      : L("\(skipped.count) pull requests skipped", "\(skipped.count) Pull Requests übersprungen")) { open = true }
                .buttonStyle(.link).font(.caption)
                .popover(isPresented: $open, arrowEdge: .top) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("Skipped in the last pass", "Im letzten Durchlauf übersprungen")).font(.headline)
                            ForEach(skipped) { s in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(Demo.mask(s.row.repo))#\(s.row.pr) \(Demo.mask(s.row.title ?? ""))").lineLimit(1)
                                    Text(Demo.mask(s.text)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }.padding(12)
                    }.frame(width: 460).frame(maxHeight: 360)
                }
        }
    }
}

struct PRsMenuSection: View {
    @ObservedObject var watch = PRsWatch.shared
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        if watch.pollable {
            Button(L("Review inbox …", "Review-Eingang …")) { openWindow(id: "prinbox"); NSApp.activate(ignoringOtherApps: true) }
        }
        if let r = watch.report, let line = PRsNews.line(r) {
            Text(line)
            if (r.summary?.conflicts ?? 0) > 0 || (r.summary?.ready ?? 0) > 0 {
                Button(L("Resolve and merge now", "Jetzt lösen und mergen")) { Task { await watch.run(["run", "--yes"]) } }.disabled(watch.busy)
            }
        }
        if watch.stoppable {
            Button(L("Stop resolving and merging", "Lösen und Mergen stoppen")) { watch.stop() }
        }
    }
}

struct PRsSettingsSection: View {
    @ObservedObject var watch = PRsWatch.shared
    @AppStorage("prsNotifications") private var notify = true
    var body: some View {
        Section(L("Pull requests", "Pull Requests")) {
            let s = watch.report?.settings
            Toggle(L("Resolve merge conflicts automatically", "Merge-Konflikte automatisch lösen"), isOn: bind(s?.autoResolve, "autoResolve"))
                .help(L("Merges the base into the branch (Claude Code resolves what git cannot) and pushes once no conflict is left; no builds or tests first. A failed one is tried again after 30 minutes. Never a rebase or force push.",
                        "Mergt die Basis in den Branch (Claude Code löst, was git nicht kann) und pusht, sobald kein Konflikt mehr da ist; vorher keine Builds oder Tests. Ein gescheiterter wird nach 30 Minuten erneut versucht. Nie Rebase oder Force-Push."))
            Picker(L("Claude model for conflicts", "Claude-Modell für Konflikte"), selection: Binding(
                get: { (s?.model ?? "").isEmpty ? "sonnet" : (s?.model ?? "sonnet") },
                set: { m in Task { await watch.run(["set", "model", m]) } })) {
                Text("Haiku").tag("haiku"); Text("Sonnet").tag("sonnet"); Text("Opus").tag("opus")
            }
            .disabled(watch.busy)
            .help(L("Haiku is about three times cheaper and enough for most conflicts; a failed one is tried again later.",
                    "Haiku ist etwa dreimal günstiger und reicht für die meisten Konflikte; ein gescheiterter wird später erneut versucht."))
            PRsLastField(value: s?.last ?? "", busy: watch.busy) { v in Task { await watch.run(["set", "last", v]) } }
            Toggle(L("Hand conflicts this Mac cannot resolve to a Claude routine", "Konflikte, die dieser Mac nicht löst, an eine Claude-Routine geben"), isOn: bind(s?.cloudResolve, "cloudResolve"))
                .help(L("When the merge here fails (git stops without conflicts, conflict markers are left, Claude has no answer or is at its limit), a Claude Code session in the cloud merges the base into the branch, resolves the conflicts and pushes. Never a rebase or force push; the next pass merges as usual.",
                        "Scheitert der Merge hier (git bricht ohne Konflikte ab, Konfliktmarker bleiben, Claude antwortet nicht oder ist im Limit), mergt eine Claude-Code-Sitzung in der Cloud die Basis in den Branch, löst die Konflikte und pusht. Nie Rebase oder Force-Push; der nächste Durchlauf mergt wie gewohnt."))
            if s?.cloudResolve == true { PRsCloudSetup(watch: watch) }
            Toggle(L("Merge green pull requests automatically", "Grüne Pull Requests automatisch mergen"), isOn: bind(s?.autoMerge, "autoMerge"))
                .help(L("Only when not a draft, mergeable, the checks are green and no changes are requested. Never with --admin. Deploys nothing.",
                        "Nur wenn kein Entwurf, mergebar, Checks grün und keine Änderungen verlangt. Nie mit --admin. Deployt nichts."))
            Toggle(L("Merge pull requests in repos without any checks", "Pull Requests in Repos ganz ohne Checks mergen"), isOn: bind(s?.mergeWithoutChecks, "mergeWithoutChecks"))
                .help(L("A repo that runs no checks at all counts as green. Off: such pull requests wait.",
                        "Ein Repo ganz ohne Checks gilt als grün. Aus: solche Pull Requests warten."))
            Toggle(L("Ignore checks (merge even when red or never run)", "Checks ignorieren (auch bei Rot oder nie gelaufen mergen)"), isOn: bind(s?.ignoreChecks, "ignoreChecks"))
                .help(L("For accounts where GitHub Actions is turned off or locked: a mergeable pull request is merged whatever its checks say. Still never with --admin.",
                        "Für Konten, in denen GitHub Actions aus oder gesperrt ist: Ein mergebarer Pull Request wird gemergt, egal was die Checks sagen. Weiter nie mit --admin."))
            Toggle(L("Mark drafts ready for review", "Entwürfe als bereit markieren"), isOn: bind(s?.readyDrafts, "readyDrafts"))
                .help(L("A draft that no session on this Mac works on is marked ready; the next pass may merge it.",
                        "Ein Entwurf, an dem keine Sitzung auf diesem Mac arbeitet, wird als bereit markiert; der nächste Durchlauf kann ihn mergen."))
            CapRow(title: L("Conflicts resolved per pass", "Gelöste Konflikte pro Durchlauf"), value: s?.perRun, busy: watch.busy) { n in
                Task { await watch.run(["set", "perRun", String(n)]) }
            }
            CapRow(title: L("Conflicts resolved per day", "Gelöste Konflikte pro Tag"), value: s?.perDay, busy: watch.busy) { n in
                Task { await watch.run(["set", "perDay", String(n)]) }
            }
            CapRow(title: L("Merges per pass", "Merges pro Durchlauf"), value: s?.mergesPerRun, busy: watch.busy) { n in
                Task { await watch.run(["set", "mergesPerRun", String(n)]) }
            }
            Toggle(L("Run every 5 minutes", "Alle 5 Minuten ausführen"), isOn: Binding(
                get: { watch.report?.schedule ?? false },
                set: { on in Task { await watch.run(["schedule", on ? "on" : "off"]) } }))
                .help(L("The first pass only reports what it would do.", "Der erste Durchlauf zeigt nur, was er tun würde."))
            Toggle(L("Notify me about conflicts and merges", "Bei Konflikten und Merges benachrichtigen"), isOn: $notify)
            if let e = watch.fetchError { ErrorText(e) }
            if let m = watch.message { Text(m).font(.caption).foregroundStyle(.secondary) }
        }
        .disabled(watch.busy)
        .task { await watch.refresh() }
    }

    private func bind(_ value: Bool?, _ key: String) -> Binding<Bool> {
        Binding(get: { value ?? false }, set: { on in Task { await watch.run(["set", key, on ? "on" : "off"]) } })
    }
}

/// The Claude account in the window's footer, always in sight: the e-mail it is signed in to, how much of its limit is
/// used and when it resets; red when it is at its limit or signed out. A click opens the details with a button to sign
/// in to another account (the next pass uses it).
enum ClaudeLimitText {
    /// The checked use is older than 30 minutes (or was never checked).
    static func stale(_ at: Double?, now: Double) -> Bool { guard let at, at > 0 else { return true }; return now - at > 1800 }
    static func window(_ key: String) -> String {
        switch key {
        case "five_hour": return L("5 hours", "5 Stunden")
        case "seven_day": return L("Week", "Woche")
        case "seven_day_opus": return L("Week (Opus)", "Woche (Opus)")
        case "seven_day_sonnet": return L("Week (Sonnet)", "Woche (Sonnet)")
        default: return key.replacingOccurrences(of: "_", with: " ")
        }
    }
    static func when(_ t: Double?, locale: Locale = uiLocale) -> String {
        guard let t, t > 0 else { return "" }
        let f = DateFormatter(); f.locale = locale; f.setLocalizedDateFormatFromTemplate("EEE d MMM jmm")
        return f.string(from: Date(timeIntervalSince1970: t))
    }
    /// How long until `t`, short: "in 1 d 23 h", "in 3 h 20 min", "in 12 min"; empty when past or unknown. Pure.
    static func until(_ t: Double?, now: Double = Date().timeIntervalSince1970) -> String {
        guard let t, t > now else { return "" }
        let m = Int(((t - now) / 60).rounded(.up)), d = m / 1440, h = (m % 1440) / 60, mm = m % 60
        if d > 0 { return L("in \(d) d \(h) h", "in \(d) T \(h) Std.") }
        if h > 0 { return L("in \(h) h \(mm) min", "in \(h) Std. \(mm) Min.") }
        return L("in \(mm) min", "in \(mm) Min.")
    }
    /// Whether the weekly use lasts until the reset, at the pace of the week so far. nil for other windows, a window
    /// that has just begun (under 5 % of the week, too noisy) or without figures. Pure (IDEEN-NACHTRAG 40).
    static func forecast(key: String, utilization: Double?, resetsAt: Double?, now: Double = Date().timeIntervalSince1970) -> String? {
        guard key.hasPrefix("seven_day"), let u = utilization, let r = resetsAt, r > now else { return nil }
        let week = 604800.0, left = r - now
        guard left <= week else { return nil }
        let elapsed = week - left
        guard elapsed >= week * 0.05 else { return nil }
        if u >= 1 { return L("Used up; back \(until(r)).", "Aufgebraucht; wieder \(until(r)).") }
        guard u > 0 else { return L("Nothing used so far.", "Bisher nichts verbraucht.") }
        let rate = u / elapsed
        let toFull = (1 - u) / rate
        if toFull >= left {
            return L("At this pace the week lasts until the reset (about \(percent(rate * week)) in total).",
                     "In diesem Tempo reicht die Woche bis zum Reset (etwa \(percent(rate * week)) insgesamt).")
        }
        let gone = until(now + toFull)
        return L("At this pace it runs out \(gone), \(until(r).replacingOccurrences(of: "in ", with: "")) before the reset.",
                 "In diesem Tempo ist sie \(gone) leer, \(until(r).replacingOccurrences(of: "in ", with: "")) vor dem Reset.")
    }
    static func percent(_ u: Double?) -> String { "\(Int(((u ?? 0) * 100).rounded())) %" }
    static func plan(_ p: String?) -> String {
        switch p ?? "" {
        case "max_20x": return "Max 20×"
        case "max_5x": return "Max 5×"
        case "": return ""
        default: return (p ?? "").replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
    /// The short footer line: "Claude · Week: 12 % used · resets Tue 11:00". The e-mail address is only in the
    /// popover: the footer is always on screen.
    static func line(_ c: PRsReport.Claude) -> String {
        guard c.signedIn == true else { return L("Claude: not signed in", "Claude: nicht angemeldet") }
        var parts = ["Claude"]
        let top = c.limit?.unifiedWindows?.max(by: { ($0.value.utilization ?? 0) < ($1.value.utilization ?? 0) })
        if let w = top { parts.append(window(w.key) + ": " + L("\(percent(w.value.utilization)) used", "\(percent(w.value.utilization)) verbraucht")) }
        if c.down == true {
            parts.append(L("at its limit", "im Limit"))
            if let r = c.limit?.resetsAt { parts.append(L("back \(when(r))", "wieder ab \(when(r))")) }
        } else if let r = top?.value.resetsAt, r > 0 {
            parts.append(L("resets \(when(r))", "Reset \(when(r))"))
        }
        return parts.joined(separator: " · ")
    }
    /// Every limit window, one line each, for the footer's tooltip: the line itself names only the fullest.
    static func windows(_ c: PRsReport.Claude) -> String {
        (c.limit?.unifiedWindows ?? [:]).sorted { $0.key < $1.key }
            .map { "\(window($0.key)): " + L("\(percent($0.value.utilization)) used", "\(percent($0.value.utilization)) verbraucht") }
            .joined(separator: "\n")
    }
}

/// The account on its own, apart from the slow pull request report: `deploys prs claude --cached --json` every 2 min
/// (local, no Claude call) so a sign-in to another account shows at once, and `deploys prs claude --json` (one short
/// Claude call for the limits) when the refresh button is clicked.
@MainActor final class ClaudeAccountWatch: ObservableObject {
    static let shared = ClaudeAccountWatch()
    @Published private(set) var info: PRsReport.Claude?
    @Published private(set) var checking = false
    private var timer: Timer?
    private var lastAutoProbe: Double = 0
    /// The account to switch to while this one is at its limit; only a click switches.
    @Published private(set) var suggestion: ClaudeProfile?
    /// `deploys opus-saver status --json` (local files only).
    struct OpusSaver: Decodable, Equatable { let since: Double?; let asked: Int? }
    @Published private(set) var saver: OpusSaver?

    func loadSaver() async {
        saver = try? await Tool.json(["opus-saver", "status", "--json"], as: OpusSaver.self, timeout: 30)
    }

    func stopSaver() async {
        do { _ = try await Tool.run(["opus-saver", "off"], timeout: 30) }
        catch {
            Store.current?.show(Store.Toast(text: L("Opus saving stays on: ", "Der Opus-Sparmodus bleibt an: ") + LogTools.maskSecrets((error as? ToolError)?.message ?? error.localizedDescription), ok: false))
        }
        await loadSaver()
    }

    private func suggest(_ down: Bool) async {
        guard down else { suggestion = nil; return }
        let all = try? await Tool.json(["prs", "claude", "accounts", "--json"], as: [ClaudeProfile].self, timeout: 60)
        suggestion = ClaudeProfile.suggestion(all ?? [])
    }

    func use(_ name: String) async {
        do { _ = try await Tool.run(["prs", "claude", "use", name], timeout: 20) }
        catch {
            Store.current?.show(Store.Toast(text: L("The account was not switched: ", "Das Konto wurde nicht gewechselt: ") + LogTools.maskSecrets((error as? ToolError)?.message ?? error.localizedDescription), ok: false))
            return
        }
        suggestion = nil
        await load(probe: false)
    }
    func start() {
        guard timer == nil else { return }
        Task { await load(probe: false); await loadSaver() }
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { _ in
            // Not while the screens sleep: nobody sees the account then, and the next look after waking catches up.
            Task { @MainActor in guard !PollPace.screensAsleep else { return }; await ClaudeAccountWatch.shared.load(probe: false); await ClaudeAccountWatch.shared.loadSaver() }
        }
        timer?.tolerance = 12
    }
    /// Each read gets a number; an answer that is no longer the newest is dropped, so a slow read started before
    /// `use` cannot put the account switched away from back.
    private var generation = 0
    func load(probe: Bool) async {
        if probe { checking = true }
        defer { if probe { checking = false } }
        generation += 1
        let mine = generation
        if let c = try? await Tool.json(["prs", "claude", "--json"] + (probe ? [] : ["--cached"]), as: PRsReport.Claude.self, timeout: probe ? 120 : 20) {
            guard mine == generation else { return }
            let wasDown = info?.down == true
            if info != c { info = c }
            if (c.down == true) != wasDown { await suggest(c.down == true) }
            // The cached use is only renewed when a pass asks Claude; with no pass for a while it stayed at an old value
            // (0 % for hours). Older than 30 minutes: ask again once.
            let now = Date().timeIntervalSince1970
            if !probe, !checking, now - lastAutoProbe > 1800, ClaudeLimitText.stale(c.checkedAt, now: now) {
                lastAutoProbe = now; await load(probe: true)
            }
        }
    }
}

struct ClaudeAccountChip: View {
    @ObservedObject var watch = PRsWatch.shared
    @ObservedObject var account = ClaudeAccountWatch.shared
    @State private var open = false
    var body: some View {
        HStack(spacing: 6) {
            chip
            if let s = account.saver, let since = s.since {
                // Short in the footer; the date and the number asked are in the tooltip (the footer ran out of room).
                Text(L("Opus saving on · \(s.asked ?? 0) asked", "Opus-Sparmodus an · \(s.asked ?? 0) gefragt"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .help(L("Opus saving mode active since \(ClaudeLimitText.when(since)), \(s.asked ?? 0) sessions asked",
                            "Opus-Sparmodus aktiv seit \(ClaudeLimitText.when(since)), \(s.asked ?? 0) Sitzungen gefragt"))
                Button(L("Turn off", "Ausschalten")) { Task { await account.stopSaver() } }
                    .buttonStyle(.link).font(.caption)
                    .help(L("Stops asking Opus sessions to use Sonnet. Turn it on again with `deploys opus-saver on`.",
                            "Hört auf, Opus-Sitzungen um Sonnet zu bitten. Wieder an mit `deploys opus-saver on`."))
            }
            if let s = account.suggestion {
                let free = ClaudeLimitText.percent(1 - (s.usage?.week ?? 0))
                Button(L("Use \(s.name == "default" ? "Default" : s.name) (\(free) left)", "\(s.name == "default" ? "Standard" : s.name) verwenden (\(free) frei)")) {
                    Task { await account.use(s.name) }
                }
                .buttonStyle(.link).font(.caption)
            }
            // Only next to the account it checks: alone in the footer the arrow says nothing.
            if (account.info ?? watch.report?.claude) != nil {
                Button { Task { await account.load(probe: true) } } label: {
                    if account.checking { ProgressView().controlSize(.mini).accessibilityLabel(L("Loading", "Lädt")) } else { Image(systemName: "arrow.clockwise") }
                }
                .buttonStyle(.borderless).font(.caption)
                .disabled(account.checking)
                .help(L("Check the Claude account and its limits now", "Claude-Konto und Limits jetzt prüfen"))
                .accessibilityLabel(L("Check the Claude account now", "Claude-Konto jetzt prüfen"))
            }
        }
        .onAppear { account.start() }
    }

    @ViewBuilder private var chip: some View {
        if let c = account.info ?? watch.report?.claude {
            let down = c.down == true || c.signedIn != true
            Button { open = true } label: {
                Label(ClaudeLimitText.line(c), systemImage: down ? "exclamationmark.circle.fill" : "person.crop.circle")
                    .font(.caption)
                    .foregroundStyle(down ? Color.dangerText : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(L("The Claude account that resolves conflicts and fixes pull requests. Click for its limits and to switch accounts.",
                    "Das Claude-Konto, das Konflikte löst und Pull Requests repariert. Klick: Limits und Konto wechseln.")
                  + (c.signedIn == true && !ClaudeLimitText.windows(c).isEmpty ? "\n" + ClaudeLimitText.windows(c) : ""))
            .popover(isPresented: $open, arrowEdge: .top) { details(c) }
        }
    }

    private static func untilSuffix(_ r: Double) -> String {
        let u = ClaudeLimitText.until(r); return u.isEmpty ? "" : " (\(u))"
    }

    @ViewBuilder private func details(_ c: PRsReport.Claude) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Claude account", "Claude-Konto")).font(.headline)
            if c.signedIn == true {
                LabeledContent(L("E-mail", "E-Mail")) { CopyableEmail(email: c.email ?? "") }
                if !ClaudeLimitText.plan(c.plan).isEmpty { LabeledContent(L("Plan", "Tarif"), value: ClaudeLimitText.plan(c.plan)) }
                LabeledContent(L("Status", "Status"), value: c.down == true ? L("At its limit: conflicts and fixes wait", "Im Limit: Konflikte und Reparaturen warten")
                                                                           : L("Available", "Verfügbar"))
                    .foregroundStyle(c.down == true ? Color.dangerText : Color.primary)
                if let ws = c.limit?.unifiedWindows, !ws.isEmpty {
                    Divider()
                    ForEach(ws.keys.sorted(), id: \.self) { k in
                        let w = ws[k]!
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(ClaudeLimitText.window(k)).bold()
                                Spacer()
                                Text(L("\(ClaudeLimitText.percent(w.utilization)) used", "\(ClaudeLimitText.percent(w.utilization)) verbraucht"))
                            }
                            ProgressView(value: min(1, max(0, w.utilization ?? 0)))
                                .tint((w.utilization ?? 0) >= 1 ? .red : ((w.utilization ?? 0) >= 0.8 ? .orange : .accentColor))
                            if let r = w.resetsAt, r > 0 {
                                Text(L("Resets \(ClaudeLimitText.when(r))", "Wird zurückgesetzt: \(ClaudeLimitText.when(r))") + Self.untilSuffix(r)).font(.caption).foregroundStyle(.secondary)
                                if let f = ClaudeLimitText.forecast(key: k, utilization: w.utilization, resetsAt: r) {
                                    Text(f).font(.caption).foregroundStyle((w.utilization ?? 0) >= 1 || f.contains("runs out") || f.contains("leer") ? Color.dangerText : Color.secondary)
                                }
                            }
                        }
                    }
                } else {
                    Text(L("No limit reported yet: Claude reports it once usage gets close to a limit.",
                           "Noch kein Limit gemeldet: Claude meldet es, sobald die Nutzung in die Nähe eines Limits kommt."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let why = c.why, !why.isEmpty { Text(why).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                if let t = c.checkedAt { Text(L("Checked \(ClaudeLimitText.when(t))", "Geprüft: \(ClaudeLimitText.when(t))")).font(.caption2).foregroundStyle(.tertiary) }
            } else {
                Text(L("Not signed in: conflicts and fixes wait.", "Nicht angemeldet: Konflikte und Reparaturen warten.")).foregroundStyle(Color.dangerText)
            }
            PrsUsageList()
            Divider()
            ClaudeProfilesList()
            Divider()
            HStack {
                Button(L("Sign in to another account …", "Mit anderem Konto anmelden …")) { open = false; Self.signInSaved() }
                    .buttonStyle(.borderedProminent)
                Button(account.checking ? L("Checking …", "Prüfe …") : L("Check now", "Jetzt prüfen")) {
                    Task { await account.load(probe: true) }
                }
                .disabled(account.checking)
            }
            Text(L("Terminal opens with claude auth login; pick the account in the browser. The next pass uses it.",
                   "Das Terminal öffnet sich mit claude auth login; im Browser das Konto wählen. Der nächste Durchlauf nimmt es."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 360)
    }

    /// Always signs in into a NEW saved account folder (account-N), never over the default login, so the account stays saved
    /// and the one signed in before is not logged out.
    static func signInSaved() {
        Task {
            let known = (try? await Tool.json(["prs", "claude", "accounts", "--json"], as: [ClaudeProfile].self, timeout: 60)) ?? []
            var n = 1
            while known.contains(where: { $0.name == "account-\(n)" }) { n += 1 }
            // Without its folder the sign-in would go over the default login: say what failed and stop.
            let out: Data
            do { out = try await Tool.run(["prs", "claude", "add", "account-\(n)", "--no-open"], timeout: 20) }
            catch {
                let why = LogTools.maskSecrets((error as? ToolError)?.message ?? error.localizedDescription)
                await MainActor.run { Store.current?.show(Store.Toast(text: L("The account was not added: ", "Das Konto wurde nicht angelegt: ") + why, ok: false)) }
                return
            }
            let folder = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            await MainActor.run { signIn(folder: folder.isEmpty ? nil : folder) }
        }
    }

    /// Terminal opens a small script that runs `claude auth login` (the browser asks for the account). A .command file
    /// needs no Automation permission. Then the footer asks again, after one and after three minutes.
    static func signIn(folder: String? = nil) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("claude-sign-in.command")
        let env = folder.map { "export CLAUDE_CONFIG_DIR='" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'\n" } ?? ""
        let script = "#!/bin/zsh -l\n" + env + "echo 'Claude: sign in to another account / mit einem anderen Konto anmelden'\nclaude auth login\necho\necho 'Done. You can close this window. / Fertig. Fenster kann zu.'\n"
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            NSWorkspace.shared.open(url)
        } catch {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("claude auth login", forType: .string)
        }
        for wait in [45.0, 120.0] {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                await ClaudeAccountWatch.shared.load(probe: true)
            }
        }
    }
}

/// The conflict routine (`deploys prs cloud …`): its prompt to copy, its ID and its API token (into the keychain through
/// the script's stdin), and how many pull requests went to it.
struct PRsCloudSetup: View {
    @ObservedObject var watch: PRsWatch
    @State private var routineId = ""
    @State private var token = ""
    @State private var status: Status?
    @State private var note: String?
    struct Status: Decodable { let routine: String?; let token: Bool?; let handedOver: Int?; let lastDay: Int? }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("A routine of its own on claude.ai: attach the repos, paste the prompt, allow pushes to any branch, add an API trigger.",
                   "Eine eigene Routine auf claude.ai: Repos anhängen, Prompt einfügen, Pushes auf alle Branches erlauben, API-Trigger anlegen."))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(L("Copy prompt", "Prompt kopieren")) { Task { await copyPrompt() } }
                Button(L("Open Claude routines", "Claude-Routinen öffnen")) { NSWorkspace.shared.open(URL(string: "https://claude.ai/code/routines")!) }
            }
            HStack {
                TextField(L("Routine ID", "Routinen-ID"), text: $routineId, prompt: Text(status?.routine ?? "trig_…"))
                Button(L("Save", "Speichern")) { Task { await call(["prs", "cloud", "routine", routineId.trimmingCharacters(in: .whitespaces)]) } }
                    .disabled(!routineId.hasPrefix("trig_"))
                if status?.routine != nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.good).accessibilityLabel(L("Set", "Gesetzt")) }
            }
            HStack {
                SecureField(L("API token", "API-Token"), text: $token, prompt: Text("sk-ant-…"))
                // Kept when saving failed, so it can be tried again without pasting anew.
                Button(L("Save", "Speichern")) { Task { if await call(["prs", "cloud", "set-token"], stdin: token.trimmingCharacters(in: .whitespacesAndNewlines)) { token = "" } } }
                    .disabled(!token.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("sk-ant-"))
                if status?.token == true { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.good).accessibilityLabel(L("Saved", "Gespeichert")) }
            }
            if let n = status?.handedOver, n > 0 {
                Text(L("\(plural(n, "pull request", "pull requests")) handed over, \(status?.lastDay ?? 0) in the last 24 h", "\(plural(n, "Pull Request", "Pull Requests")) übergeben, \(status?.lastDay ?? 0) in den letzten 24 h"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
        .task { await reload() }
    }

    private func reload() async {
        if let d = try? await Tool.run(["prs", "cloud", "status", "--json"], timeout: 20) { status = try? JSONDecoder().decode(Status.self, from: d) }
    }
    @discardableResult
    private func call(_ args: [String], stdin: String? = nil) async -> Bool {
        var ok = false
        do {
            let out = try await Tool.run(args, stdin: stdin, timeout: 20)
            note = String(decoding: out, as: UTF8.self).split(separator: "\n").last.map(String.init)
            ok = true
        } catch { note = (error as? ToolError)?.message ?? error.localizedDescription }
        await reload()
        return ok
    }
    private func copyPrompt() async {
        guard let d = try? await Tool.run(["prs", "cloud", "prompt"], timeout: 10), let t = String(data: d, encoding: .utf8), !t.isEmpty else {
            note = L("The prompt came back empty.", "Der Prompt kam leer zurück."); return
        }
        Pasteboard.copy(t)
        note = L("Prompt copied. Paste it into the new routine.", "Prompt kopiert. Füge ihn in die neue Routine ein.")
    }
}


/// "Last": a pattern for titles or branches that wait until nothing else is left (e.g. ^rescue).
struct PRsLastField: View {
    let value: String
    let busy: Bool
    let save: (String) -> Void
    @State private var text = ""
    var body: some View {
        LabeledContent(L("Only at the very end (title or branch, pattern)", "Erst ganz am Ende (Titel oder Branch, Muster)")) {
            TextField("^rescue", text: $text)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 180)
                .onSubmit { save(text.trimmingCharacters(in: .whitespaces)) }
                .disabled(busy)
        }
        .help(L("Pull requests whose title or branch matches are tried only when nothing else is left to merge or resolve. Empty: none. Return saves.",
                "Pull Requests, deren Titel oder Branch passt, kommen erst dran, wenn sonst nichts mehr zu mergen oder zu lösen ist. Leer: keine. Return speichert."))
        .onAppear { text = value }
        .onChange(of: value) { _, v in text = v }
    }
}


/// Saved Claude accounts (`deploys prs claude accounts|add|use`): each signed in once and kept; one click switches the
/// account Deploy Center uses for conflicts and fixes. The Claude app keeps its own account. Nothing switches by itself.
/// At the limit: the saved account with the most left this week (signed in, not in use, usage known and under 100 %).
extension ClaudeProfile {
    static func suggestion(_ all: [ClaudeProfile]) -> ClaudeProfile? {
        all.filter { $0.loggedIn == true && $0.active != true && ($0.usage?.week ?? 1) < 1 }
            .min { ($0.usage?.week ?? 1) < ($1.usage?.week ?? 1) }
    }
}

struct ClaudeProfile: Decodable, Identifiable, Equatable {
    struct Usage: Decodable, Equatable { let week: Double?; let resetsAt: Double? }
    let name: String
    let loggedIn: Bool?
    let email: String?
    let plan: String?
    let active: Bool?
    let usage: Usage?
    var id: String { name }
}

/// `deploys prs claude plan --json`: every account with its use and reset, in the order to use them.
struct ClaudePlan: Decodable, Equatable {
    struct Account: Decodable, Identifiable, Equatable {
        let name: String
        let active: Bool
        let ready: Bool
        let week: Double?
        let resetsAt: Double?
        var id: String { name }
    }
    let auto: Bool
    let next: String?
    let accounts: [Account]
}

/// Which account is due next, so no weekly quota runs out unused, and the switch that does it by itself.
struct ClaudePlanView: View {
    @State private var plan: ClaudePlan?
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L("Quota plan", "Kontingent-Plan")).font(.subheadline.bold())
                Spacer()
                Button(L("Check all", "Alle prüfen")) { Task { await load(probe: true) } }.buttonStyle(.link).font(.caption).disabled(busy)
                    .help(L("Asks each account once for its current use (one tiny Claude call each).",
                            "Fragt jedes Konto einmal nach seinem Stand (je ein winziger Claude-Aufruf)."))
                if busy { ProgressView().controlSize(.mini).accessibilityLabel(L("Loading", "Lädt")) }
            }
            if let failure { ErrorText(failure) }
            ForEach(plan?.accounts ?? []) { a in
                Text(line(a)).font(.caption).foregroundStyle(a.name == plan?.next ? Color.primary : Color.secondary)
            }
            if let p = plan {
                Toggle(L("Switch by itself", "Selbst wechseln"), isOn: Binding(get: { p.auto }, set: { on in Task { await setAuto(on) } }))
                    .font(.caption).disabled(busy)
                    .help(L("Deploy Center uses the account with room whose week resets soonest and leaves a full one.",
                            "Deploy Center nimmt das Konto mit Platz, dessen Woche zuerst endet, und verlässt ein volles."))
            }
        }
        .task { await load(probe: false) }
    }

    private func line(_ a: ClaudePlan.Account) -> String {
        var text: String = a.name == "default" ? L("Default", "Standard") : a.name
        if let w = a.week { text += " · \(Int(w * 100)) %" }
        if let r = a.resetsAt {
            let when: String = uiDate(Date(timeIntervalSince1970: r), date: .abbreviated, time: .shortened)
            text += " · " + L("resets \(when)", "neu ab \(when)")
        }
        if a.name == plan?.next { text += " · " + L("next", "als Nächstes") }
        if !a.ready { text += " · " + L("full or signed out", "voll oder abgemeldet") }
        return text
    }

    private func load(probe: Bool) async {
        busy = true; defer { busy = false }
        let args: [String] = ["prs", "claude", "plan", "--json"] + (probe ? ["--probe"] : [])
        do { plan = try await Tool.json(args, as: ClaudePlan.self, timeout: probe ? 600 : 60); failure = nil }
        catch { failure = L("The quota plan could not be read: ", "Der Kontingent-Plan ließ sich nicht lesen: ") + Self.why(error) }
    }

    private func setAuto(_ on: Bool) async {
        busy = true; failure = nil
        var refused: String?
        do { _ = try await Tool.run(["prs", "claude", "auto", on ? "on" : "off"], timeout: 20) }
        catch { refused = L("Not switched: ", "Nicht umgeschaltet: ") + Self.why(error) }
        await load(probe: false)
        if let refused { failure = refused }
    }
    private static func why(_ error: Error) -> String {
        LogTools.maskSecrets((error as? ToolError)?.message ?? error.localizedDescription)
    }
}

struct ClaudeProfilesList: View {
    @State private var profiles: [ClaudeProfile] = []
    @State private var busy = false
    @State private var newName = ""
    @State private var failure: String?
    @State private var readFailure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Saved accounts", "Gespeicherte Konten")).font(.subheadline.bold())
            ForEach(profiles) { p in
                HStack(spacing: 8) {
                    Image(systemName: p.active == true ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(p.active == true ? Color.successText : Color.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name == "default" ? L("Default (CLI login)", "Standard (CLI-Anmeldung)") : p.name).font(.callout)
                        if p.loggedIn == true {
                            CopyableEmail(email: p.email ?? "").font(.caption).foregroundStyle(Color.secondary)
                        } else {
                            Text(L("not signed in", "nicht angemeldet")).font(.caption).foregroundStyle(Color.dangerText)
                        }
                        if p.loggedIn == true, let w = p.usage?.week {
                            Text(quota(w, resetsAt: p.usage?.resetsAt))
                                .font(.caption.monospacedDigit()).fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(w >= 0.9 ? Color.dangerText : (w >= 0.8 ? Color.warningText : Color.secondary))
                        }
                        if duplicate(p) {
                            Text(L("Same account as another entry: sign in again and pick the other account in the browser.",
                                   "Gleiches Konto wie ein anderer Eintrag: neu anmelden und im Browser das andere Konto wählen."))
                                .font(.caption2).foregroundStyle(Color.warningText).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                    if p.name == leastUsed {
                        Text(L("most left", "am meisten frei")).font(.caption2.bold()).foregroundStyle(Color.successText)
                            .help(L("Of the signed-in accounts, this one has used the least of its week. Use switches to it.",
                                    "Von den angemeldeten Konten hat dieses am wenigsten von seiner Woche verbraucht. Verwenden wechselt dorthin."))
                    }
                    if p.loggedIn != true && p.name != "default" {
                        Button(L("Sign in", "Anmelden")) { login(p.name) }.controlSize(.small)
                    } else if p.active != true {
                        Button(L("Use", "Verwenden")) { use(p.name) }.controlSize(.small).disabled(busy)
                    }
                    if p.name != "default" {
                        Menu {
                            Button(L("Sign in again …", "Neu anmelden …")) { login(p.name) }
                            Button(L("Remove …", "Entfernen …"), role: .destructive) { remove(p.name) }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(busy)
                        .accessibilityLabel(L("More for \(p.name)", "Mehr für \(p.name)")).help(L("More", "Mehr"))
                    }
                }
            }
            HStack {
                TextField(L("Name or e-mail, e.g. account2", "Name oder E-Mail, z. B. konto2"), text: $newName).textFieldStyle(.roundedBorder)
                Button(L("Add account …", "Konto hinzufügen …")) { add() }
                    .disabled(busy || Self.slug(newName).isEmpty || Self.slug(newName) == "default")
            }
            if let failure { ErrorText(failure) }
            if let readFailure { ErrorText(readFailure) }
            Text(L("Sign in once per account; it stays saved. In the browser, switch to that account on claude.ai first (otherwise the one already signed in is used). One click on Use switches the account Deploy Center uses for conflicts and fixes (the Claude app keeps its own).",
                   "Jedes Konto einmal anmelden, es bleibt gespeichert. Im Browser vorher auf claude.ai zum gewünschten Konto wechseln (sonst wird das schon angemeldete genommen). Ein Klick auf Verwenden wechselt das Konto, mit dem Deploy Center Konflikte löst und repariert (die Claude-App behält ihr eigenes)."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ClaudePlanView()
        }
        .task { await load() }
    }

    private func load() async {
        do { profiles = try await Tool.json(["prs", "claude", "accounts", "--json"], as: [ClaudeProfile].self, timeout: 60); readFailure = nil }
        catch { readFailure = L("The saved accounts could not be read: ", "Die gespeicherten Konten ließen sich nicht lesen: ") + Self.why(error) }
    }
    private static func why(_ error: Error) -> String {
        LogTools.maskSecrets((error as? ToolError)?.message ?? error.localizedDescription)
    }
    /// The signed-in, not active account with the lowest week use, when it is clearly below the active one (5 points). Nil otherwise.
    private var leastUsed: String? {
        guard let cur = profiles.first(where: { $0.active == true })?.usage?.week else { return nil }
        let best = profiles.filter { $0.active != true && $0.loggedIn == true && $0.usage?.week != nil && !duplicate($0) }
            .min { ($0.usage?.week ?? 1) < ($1.usage?.week ?? 1) }
        guard let best, let w = best.usage?.week, w + 0.05 < cur else { return nil }
        return best.name
    }
    private func duplicate(_ p: ClaudeProfile) -> Bool {
        guard p.name != "default", p.loggedIn == true, let e = p.email, !e.isEmpty else { return false }
        return profiles.contains { $0.name != p.name && $0.loggedIn == true && $0.email == e }
    }
    private func remove(_ name: String) {
        let a = NSAlert()
        a.messageText = L("Remove the account \(name)?", "Konto \(name) entfernen?")
        a.informativeText = L("Its sign-in on this Mac is deleted; the Claude account itself stays. You can add it again any time.",
                              "Die Anmeldung auf diesem Mac wird gelöscht; das Claude-Konto selbst bleibt. Du kannst es jederzeit neu hinzufügen.")
        a.addButton(withTitle: L("Cancel", "Abbrechen")); a.addButton(withTitle: L("Remove", "Entfernen")).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        busy = true; failure = nil
        Task {
            do { _ = try await Tool.run(["prs", "claude", "remove", name], timeout: 30) } catch { failure = Self.why(error) }
            await load(); busy = false
            await ClaudeAccountWatch.shared.load(probe: false)
        }
    }
    private func use(_ name: String) {
        busy = true; failure = nil
        Task {
            do { _ = try await Tool.run(["prs", "claude", "use", name], timeout: 20) } catch { failure = Self.why(error) }
            await load(); busy = false
            await ClaudeAccountWatch.shared.load(probe: true)
        }
    }
    /// Any name or e-mail becomes a folder name the script takes: dots and @ become - (letters, digits, - and _, at most 32).
    static func slug(_ s: String) -> String {
        let mapped = s.lowercased().map { c -> Character in
            (c.isASCII && (c.isLetter || c.isNumber)) || c == "_" || c == "-" ? c : "-" }
        let joined = String(mapped).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        return String(joined.prefix(32)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
    private func add() {
        let name = Self.slug(newName); busy = true; failure = nil
        Task {
            do {
                let out = try await Tool.run(["prs", "claude", "add", name, "--no-open"], timeout: 20)
                let folder = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if !folder.isEmpty { ClaudeAccountChip.signIn(folder: folder) }
                newName = ""
            } catch { failure = Self.why(error); busy = false; return }
            busy = false
            for wait in [60.0, 150.0] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                await load()
            }
        }
    }
    /// "Week: 94 % used · new quota Mon, Dec 28 at 14:00"
    private func quota(_ week: Double, resetsAt: Double?) -> String {
        let used: String = L("Week: \(ClaudeLimitText.percent(week)) used", "Woche: \(ClaudeLimitText.percent(week)) verbraucht")
        guard let r = resetsAt, r > 0 else { return used }
        let when: String = ClaudeLimitText.when(r)
        return used + " · " + L("new quota \(when)", "neues Kontingent \(when)")
    }
    private func login(_ name: String) {
        Task {
            let dir = (ProcessInfo.processInfo.environment["DEPLOYS_CONFIG"].map { URL(fileURLWithPath: $0) }
                       ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/deploys"))
                .appendingPathComponent("claude-profiles").appendingPathComponent(name).path
            ClaudeAccountChip.signIn(folder: dir)
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            await load()
        }
    }
}

/// `deploys prs-usage --json`: Claude runs and tokens of the conflict fixes per repo, last 7 days.
struct PrsUsage: Decodable, Equatable {
    struct Repo: Decodable, Equatable, Identifiable {
        let repo: String; let runs: Int; let inTokens: Double?; let outTokens: Double?; let usd: Double?
        var id: String { repo }
    }
    let days: Int?; let repos: [Repo]

    static func tokens(_ n: Double) -> String {
        n >= 1_000_000 ? DiskText.number(n / 1_000_000) + " M" : n >= 1000 ? "\(Int((n / 1000).rounded())) k" : "\(Int(n))"
    }
}

struct PrsUsageList: View {
    @State private var usage: PrsUsage?

    var body: some View {
        Group {
            if let u = usage, !u.repos.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Divider()
                    Text(L("Conflict fixes, last \(u.days ?? 7) days", "Konfliktlösung, letzte \(u.days ?? 7) Tage")).font(.subheadline.bold())
                    ForEach(u.repos.prefix(8)) { r in
                        HStack {
                            Text(Demo.mask(r.repo)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            let t = PrsUsage.tokens((r.inTokens ?? 0) + (r.outTokens ?? 0))
                            Text(L("\(plural(r.runs, "run", "runs")) · \(t) tokens", "\(plural(r.runs, "Lauf", "Läufe")) · \(t) Tokens")).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .alwaysThere()
        .task { usage = try? await Tool.json(["prs-usage", "--json"], as: PrsUsage.self, timeout: 30) }
    }
}

/// An e-mail address that copies itself to the clipboard when clicked and briefly says so.
struct CopyableEmail: View {
    let email: String
    @State private var copied = false

    var body: some View {
        Button {
            guard !email.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(email, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        } label: {
            Text(copied ? L("Copied", "Kopiert") : Demo.mask(email))
                .foregroundStyle(copied ? AnyShapeStyle(Color.successText) :AnyShapeStyle(HierarchicalShapeStyle.primary))
        }
        .buttonStyle(.plain)
        .onHover { inside in if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
        .help(L("Click to copy the e-mail address", "Klicken, um die E-Mail-Adresse zu kopieren"))
    }
}
