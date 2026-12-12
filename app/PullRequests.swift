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
    }
    struct Summary: Decodable, Equatable {
        let open: Int?; let conflicts: Int?; let unknown: Int?; let ready: Int?; let red: Int?; let behind: Int?
        let resolving: Int?; let mergedToday: Int?; let resolvedToday: Int?; let failedToday: Int?
    }
    struct Row: Decodable, Equatable, Identifiable {
        let repo: String; let pr: Int; let title: String?; let url: String?; let state: String?; let why: String?; let key: String?
        var id: String { key ?? "\(repo)#\(pr)" }
    }
    struct Event: Decodable, Equatable {
        let at: Int?; let kind: String?; let repo: String?; let pr: Int?; let key: String?; let title: String?; let result: String?; let detail: String?
    }
    struct Failure: Decodable, Equatable { let error: String? }
    let settings: Settings?; let schedule: Bool?; let summary: Summary?
    let conflicts: [Row]?; let events: [Event]?; let errors: [Failure]?
}

/// Pure: the notifications not yet sent. One per repo#pr:headOid for a conflict, one per event (merged, failed).
enum PRsNews {
    static func notes(_ r: PRsReport, seen: Set<String>) -> [(id: String, title: String, body: String)] {
        var out: [(id: String, title: String, body: String)] = []
        for c in r.conflicts ?? [] where !seen.contains("conflict:" + c.id) {
            out.append(("conflict:" + c.id, L("Merge conflict: \(c.repo)#\(c.pr)", "Merge-Konflikt: \(c.repo)#\(c.pr)"), c.title ?? ""))
        }
        for e in r.events ?? [] {
            guard let key = e.key, let kind = e.kind, let result = e.result, result != "would" else { continue }
            let id = kind + ":" + result + ":" + key
            guard !seen.contains(id) else { continue }
            let name = "\(e.repo ?? "")#\(e.pr ?? 0)"
            let title: String
            switch (kind, result) {
            case ("merge", "merged"): title = L("Merged: \(name)", "Gemergt: \(name)")
            case (_, "pushed"): title = L("Conflict resolved: \(name)", "Konflikt gelöst: \(name)")
            case (_, "failed"): title = L("Could not finish \(name)", "\(name) nicht geschafft")
            default: continue
            }
            out.append((id, title, e.detail ?? e.title ?? ""))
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
        if let n = s.resolving, n > 0 { parts.append(L("\(n) resolving", "\(n) wird gelöst")) }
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
    @Published private(set) var busy = false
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
    }
    private var lastPoll: Date?
    private var inFlight = false

    func refresh() async {
        // One run at a time: the timer, the Settings page and every click ask for a refresh.
        guard !inFlight else { return }
        inFlight = true; defer { inFlight = false }
        lastPoll = Date()
        do {
            let r = try await Tool.json(["prs", "--json"], as: PRsReport.self, timeout: 60)
            report = r
            if (r.errors ?? []).isEmpty { tell(r) }
        } catch {
            message = (error as? ToolError)?.message ?? error.localizedDescription
        }
    }

    /// Without a GitHub login `deploys prs` has nothing to ask: no polling (an unknown answer still polls).
    var pollable: Bool { Store.current?.doctor?.githubLoggedIn != false }

    private func tell(_ r: PRsReport) {
        let d = UserDefaults.standard
        let first = d.object(forKey: seenKey) == nil
        let old = d.stringArray(forKey: seenKey) ?? []
        let news = PRsNews.notes(r, seen: Set(old))
        guard !news.isEmpty || first else { return }
        if !first && d.object(forKey: "prsNotifications") as? Bool ?? true {
            for g in PRsNews.grouped(news) { Notify.remind(g.title, g.body, id: "prs-" + (g.ids.count == 1 ? g.ids[0] : "group")) }
        }
        d.set(PRsNews.remember(old, news.map(\.id)), forKey: seenKey)
    }

    /// Resolving, merging and the two automatic switches change other people's repos: owner check, and the list shown first.
    private func confirmed(_ args: [String]) async -> Bool {
        let isRun = args.first == "run"
        let switchesOn = args.first == "set" && args.count >= 3 && ["autoMerge", "autoResolve", "mergeWithoutChecks", "ignoreChecks", "readyDrafts"].contains(args[1]) && args[2] == "on"
        guard isRun || switchesOn else { return true }
        guard await OwnerCheck.confirm(isRun ? L("resolve and merge pull requests", "Pull Requests lösen und mergen")
                                             : L("let pull requests be handled automatically", "Pull Requests automatisch bearbeiten lassen")) else { return false }
        let rows = report?.conflicts ?? []
        let a = NSAlert()
        a.messageText = isRun ? L("Resolve and merge now?", "Jetzt lösen und mergen?") : L("Switch this on?", "Das einschalten?")
        let list = rows.prefix(10).map { "• \($0.repo)#\($0.pr) \($0.title ?? "")" }.joined(separator: "\n")
        let ready = report?.summary?.ready ?? 0
        a.informativeText = (isRun
            ? L("These pull requests get the base merged in, and green ones are merged (never with --admin):", "In diese Pull Requests wird die Basis gemergt, grüne werden gemergt (nie mit --admin):")
            : L("From now on, without asking again: conflicts are resolved and/or green pull requests merged. Right now:", "Ab jetzt ohne Nachfrage: Konflikte werden gelöst bzw. grüne Pull Requests gemergt. Aktuell:"))
            + "\n\n" + (list.isEmpty ? "" : list + (rows.count > 10 ? "\n…" : "") + "\n")
            + L("\(ready) ready to merge", "\(ready) bereit zum Mergen")
        a.addButton(withTitle: isRun ? L("Resolve and merge", "Lösen und mergen") : L("Switch on", "Einschalten"))
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertFirstButtonReturn
    }

    /// `deploys prs set …`, `deploys prs schedule …` or `deploys prs run --yes`: always after a click.
    func run(_ args: [String]) async {
        guard await confirmed(args) else { return }
        busy = true; defer { busy = false }
        do {
            let out = try await Tool.run(["prs"] + args, timeout: args.first == "run" ? 3600 : 30)
            message = String(decoding: out, as: UTF8.self).split(separator: "\n").last.map(String.init)
        } catch {
            message = (error as? ToolError)?.message ?? error.localizedDescription
        }
        await refresh()
    }
}

struct PRsMenuSection: View {
    @ObservedObject var watch = PRsWatch.shared
    var body: some View {
        if let r = watch.report, let line = PRsNews.line(r) {
            Text(line)
            if (r.summary?.conflicts ?? 0) > 0 || (r.summary?.ready ?? 0) > 0 {
                Button(L("Resolve and merge now", "Jetzt lösen und mergen")) { Task { await watch.run(["run", "--yes"]) } }.disabled(watch.busy)
            }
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
                .help(L("Merges the base into the branch (Claude Code resolves what git cannot) and pushes only when the checks pass. Never a rebase or force push.",
                        "Merged die Basis in den Branch (Claude Code löst, was git nicht kann) und pusht nur, wenn die Checks grün sind. Nie Rebase oder Force-Push."))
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
            if let m = watch.message { Text(m).font(.caption).foregroundStyle(.secondary) }
        }
        .disabled(watch.busy)
        .task { await watch.refresh() }
    }

    private func bind(_ value: Bool?, _ key: String) -> Binding<Bool> {
        Binding(get: { value ?? false }, set: { on in Task { await watch.run(["set", key, on ? "on" : "off"]) } })
    }
}
