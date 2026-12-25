// Deploy Center — Settings > Claude: the Codex bug scan (`deploys codex`, lib/x-codex.sh). A button runs it now for one
// repo or all of them, a switch runs it every morning (`deploys codex schedule on|off`), and the newest result
// (`deploys codex last --json`) is listed: severity, repo, file and line, what goes wrong. Codex only reads; nothing here
// fixes, merges or deploys.

import SwiftUI

/// `deploys codex last --json`. Every field is optional, so an older or newer script still decodes.
struct CodexScanResult: Decodable, Equatable {
    struct Finding: Decodable, Equatable {
        let severity: String?; let file: String?; let line: Int?; let title: String?; let detail: String?
        var category: String?; var confidence: String?
        /// Claude's second opinion: real or not, and why.
        var confirmed: Bool?; var opinion: String?
        /// From `deploys codex open` and `overview`: a lasting id, since when, the commit read, and what became of it.
        var id: String?; var first: String?; var commit: String?
        var result: String?; var reason: String?; var note: String?; var until: String?; var pr: String?; var merged: String?; var sentAt: String?
    }
    struct Repo: Decodable, Equatable { let repo: String?; let status: String?; let error: String?; let findings: [Finding]? }
    let at: String?
    let findings: Int?
    let repos: [Repo]?
}

/// `deploys codex open --json`: how many findings are open over all scans.
struct CodexOpenCount: Decodable, Sendable { let findings: Int?; let high: Int? }

/// Pure: what the settings show for one result.
enum CodexScanText {
    struct Row: Hashable { let headline: String; let detail: String; let rank: Int }

    static func rank(_ s: String?) -> Int { ["high": 0, "medium": 1, "low": 2][s ?? ""] ?? 3 }

    static func severity(_ s: String?) -> String {
        switch s {
        case "high": return L("high", "hoch")
        case "medium": return L("medium", "mittel")
        case "low": return L("low", "niedrig")
        default: return s ?? "?"
        }
    }

    /// One row per finding, the most severe first (in their order within a severity).
    static func rows(_ r: CodexScanResult) -> [Row] {
        var all: [Row] = []
        for repo in r.repos ?? [] {
            let name = Demo.mask(repo.repo ?? "?")
            for f in repo.findings ?? [] {
                let head = "[\(severity(f.severity))] \(name) · \(f.file ?? "?"):\(f.line ?? 0)  \(f.title ?? "")"
                all.append(Row(headline: head, detail: f.detail ?? "", rank: rank(f.severity)))
            }
        }
        let indexed = Array(all.enumerated())
        let sorted = indexed.sorted { a, b in a.element.rank != b.element.rank ? a.element.rank < b.element.rank : a.offset < b.offset }
        return sorted.map { $0.element }
    }

    static func summary(_ r: CodexScanResult) -> String {
        let repos = r.repos ?? []
        let scanned = repos.filter { $0.status == "scanned" }.count
        let unchanged = repos.filter { $0.status == "unchanged" }.count
        let n = r.findings ?? 0
        var s = L("\(n) finding(s) in \(scanned) scanned repo(s)", "\(n) Fund(e) in \(scanned) geprüften Repo(s)")
        if unchanged > 0 { s += L(", \(unchanged) unchanged", ", \(unchanged) unverändert") }
        return s
    }

    /// Without findings and errors: an all-clear only when a repo was read. "unchanged" or "no origin" were not.
    static func nothingFound(_ r: CodexScanResult) -> String {
        (r.repos ?? []).contains { $0.status == "scanned" } ? L("No bugs found.", "Keine Bugs gefunden.")
            : L("No repo was read in this run.", "In diesem Lauf wurde kein Repo gelesen.")
    }

    static func errors(_ r: CodexScanResult) -> [String] {
        (r.repos ?? []).filter { $0.status == "error" }.map { "\(Demo.mask($0.repo ?? "?")): \($0.error ?? "")" }
    }

    /// The line next to the spinner: which repo of how many, once the scan has said so.
    static func progress(_ s: CodexFixAllStatus.Scan?, hideNames: Bool) -> String {
        guard let s, let total = s.total, total > 0 else { return L("Codex is reading … a few minutes per repo.", "Codex liest … ein paar Minuten je Repo.") }
        let n = min((s.done ?? 0) + 1, total)
        let name = hideNames ? "" : (s.repo.map { " \($0)" } ?? "")
        return L("Codex is reading\(name) – repo \(n) of \(total)", "Codex liest\(name) – Repo \(n) von \(total)")
    }

    static func when(_ r: CodexScanResult) -> String? {
        guard let a = r.at, let d = ISO8601DateFormatter().date(from: a) else { return nil }
        return uiDate(d, date: .abbreviated, time: .shortened)
    }
}

/// The pill next to "Speed": the two bug checks, both in Settings > Claude. It starts nothing by itself.
struct CheckMenu: View {
    let open: (_ anchor: String) -> Void
    /// Every open Codex finding, the same number as in the Info Center; 0 shows none.
    @ObservedObject private var watch = InfoWatch.shared
    private var findings: Int { watch.open ?? 0 }
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Menu {
            Button(L("Info Center: found and changed", "Info-Center: Funde und Änderungen")) { openWindow(id: "info") }
            Divider()
            Button(L("Check with Codex …", "Mit Codex prüfen …")) { open("codex") }
            Button(L("Nightly check: semgrep, gitleaks, Claude …", "Nächtliche Prüfung: semgrep, gitleaks, Claude …")) { open("nightly") }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "ladybug").accessibilityHidden(true)
                Text(L("Code checks", "Code-Prüfungen") + (findings > 0 ? " (\(findings))" : "")).font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(Color.secondary)
            .overlay(Capsule().stroke(Color.secondary.opacity(0.4)))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .layoutPriority(2)
        .task { InfoWatch.shared.start() }
        .help(L("Check the repos for bugs and leaked keys. The number in brackets: open findings.", "Repos auf Bugs und geleakte Keys prüfen. Die Zahl in Klammern: offene Funde."))
        .accessibilityLabel(L("Check the repos", "Repos prüfen"))
    }
}

struct CodexScanSettings: View {
    private struct Status: Decodable { let scheduled: Bool?; let codex: Bool? }
    private struct RepoList: Decodable { struct R: Decodable, Hashable { let name: String?; let path: String? }; let repos: [R]? }
    /// Empty: every repo.
    @State private var only = ""
    @State private var repos: [RepoList.R] = []
    @State private var on = false
    @State private var installed = true
    @State private var result: CodexScanResult?
    @State private var open: CodexOpenCount?
    @State private var busy = false
    @State private var scanning = false
    /// The repo being read by any scan, also one this view did not start (the view was rebuilt, the schedule, the terminal).
    @State private var progress: CodexFixAllStatus.Scan?
    @State private var message: String?
    private var scanBusy: Bool { scanning || progress != nil }

    var body: some View {
        Section {
            Picker(L("Repo", "Repo"), selection: $only) {
                Text(L("All repos", "Alle Repos")).tag("")
                // The path, not the name: two owners can have a repo of the same name.
                ForEach(repos, id: \.self) { Text(Demo.mask($0.name ?? "?")).tag($0.path ?? $0.name ?? "") }
            }
            .disabled(scanBusy)
            scanRow
            Toggle(L("Every morning at 06:00: scan the new commits", "Jeden Morgen um 06:00: die neuen Commits prüfen"),
                   isOn: Binding(get: { on }, set: { v in Task { await schedule(v) } }))
                .disabled(busy || scanning || !installed)
            Text(hint).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            if let n = open?.findings {
                Text(L("Open over all scans: \(n), \(open?.high ?? 0) high (Info Center)", "Offen über alle Prüfungen: \(n), \(open?.high ?? 0) hoch (Info-Center)")).font(.callout)
            }
            if let r = result { resultView(r) }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
        } header: {
            Text(L("Codex bug scan", "Codex-Bugsuche"))
        }
        .task { await reload() }
        // While a scan runs: how far it is; once it has ended, the result.
        .task(id: scanBusy) {
            guard scanBusy else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { return }
                await readProgress()
                // In a task of its own: this one is cancelled as soon as scanBusy turns false, the reload must not be.
                if progress == nil && !scanning { Task { await reload() }; return }
            }
        }
    }

    /// The `scan` field of the fix-all status: there only while a scan holds the lock. A failed read keeps the last one.
    private func readProgress() async {
        if let s = try? await Tool.json(["codex", "fix-all", "status", "--json"], as: CodexFixAllStatus.self, timeout: 30) { progress = s.scan }
    }

    private var hint: String {
        installed
            ? L("OpenAI Codex reads the commits since the last scan (the first time the whole repo) and lists bugs. The scan only reads; Fix all in the Info Center fixes the findings. In the terminal: deploys codex.",
                "OpenAI Codex liest die Commits seit der letzten Prüfung (beim ersten Mal das ganze Repo) und listet Bugs. Die Prüfung liest nur; „Alles beheben“ im Info-Center behebt die Funde. Im Terminal: deploys codex.")
            : L("Codex is not installed. In the terminal: npm i -g @openai/codex, then run codex once and sign in.",
                "Codex ist nicht installiert. Im Terminal: npm i -g @openai/codex, dann einmal codex starten und anmelden.")
    }

    private var scanRow: some View {
        HStack {
            Button(L("Check with Codex now", "Jetzt mit Codex prüfen")) { Task { await scanNow() } }
                .disabled(busy || scanBusy || !installed)
            if scanBusy {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
                let line = CodexScanText.progress(progress, hideNames: Demo.on)
                Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(line)
            }
        }
    }

    private func resultView(_ r: CodexScanResult) -> some View {
        let rows = CodexScanText.rows(r)
        let errors = CodexScanText.errors(r)
        let title = L("Latest scan", "Letzte Prüfung") + (CodexScanText.when(r).map { " · \($0)" } ?? "") + " · " + CodexScanText.summary(r)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout.weight(.semibold))
            if rows.isEmpty && errors.isEmpty { Text(CodexScanText.nothingFound(r)).font(.callout) }
            ForEach(rows, id: \.self) { row in
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.headline).font(.callout).foregroundStyle(row.rank == 0 ? Color.red : Color.primary)
                    if !row.detail.isEmpty { Text(row.detail).font(.caption).foregroundStyle(.secondary) }
                }
                .textSelection(.enabled)
            }
            ForEach(errors, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange).textSelection(.enabled) }
        }
    }

    private func reload() async {
        await readProgress()
        if let d = try? await Tool.run(["codex", "schedule", "status", "--json"], timeout: 30),
           let s = try? JSONDecoder().decode(Status.self, from: d) {
            on = s.scheduled ?? false
            installed = s.codex ?? true
        }
        if repos.isEmpty, let d = try? await Tool.run(["repos", "status", "--no-fetch", "--json"], timeout: 60),
           let l = try? JSONDecoder().decode(RepoList.self, from: d) {
            repos = (l.repos ?? []).filter { $0.name != nil }.sorted { ($0.name ?? "").localizedCaseInsensitiveCompare($1.name ?? "") == .orderedAscending }
        }
        open = try? await Tool.json(["codex", "open", "--json"], as: CodexOpenCount.self, timeout: 30)
        if let d = try? await Tool.run(["codex", "last", "--json"], timeout: 30) {
            result = try? JSONDecoder().decode(CodexScanResult.self, from: d)
        }
    }

    private func schedule(_ v: Bool) async {
        busy = true; defer { busy = false }
        do {
            let out = try await Tool.run(v ? ["codex", "schedule", "on"] : ["codex", "schedule", "off"], timeout: 60)
            message = String(decoding: out, as: UTF8.self).split(separator: "\n").last.map(String.init)
        } catch { message = (error as? ToolError)?.message ?? error.localizedDescription }
        await reload()
    }

    /// A click: the scan now, for the chosen repo or all of them; the result is shown here (no notification).
    private func scanNow() async {
        scanning = true; message = nil; defer { scanning = false }
        var args = ["codex", "--no-notify", "--json"]
        if !only.isEmpty { args += ["--only", only] }
        // All repos the first time can take hours; one repo a few minutes.
        let limit: Double = only.isEmpty ? 6 * 3600 : 3600
        do { _ = try await Tool.run(args, timeout: limit) }
        catch { message = (error as? ToolError)?.message ?? error.localizedDescription }
        await reload()
    }
}
