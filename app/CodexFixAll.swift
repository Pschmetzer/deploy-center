// Deploy Center — the "Fix all" bar of the Info Center: starts `deploys codex fix-all` (scan, then Claude on this Mac
// works through the open Codex findings, one fix pull request per repo), shows how far it is and stops it. The work runs
// outside the app (lib/x-codexfixall.sh), so closing the window or the app does not end it.

import SwiftUI

/// `deploys codex fix-all status --json`.
struct CodexFixAllStatus: Decodable, Sendable {
    struct Problem: Decodable, Sendable { let repo: String?; let error: String? }
    struct Run: Decodable, Sendable {
        let step: String?; let repo: String?; let done: Int?; let total: Int?
        let fixed: Int?; let dismissed: Int?; let skipped: Int?; let prs: [String]?; let errors: [Problem]?
    }
    struct Item: Decodable, Sendable { let file: String?; let title: String?; let reason: String? }
    let running: Bool?
    let auto: Bool?
    let run: Run?
    let notABug: [Item]?
    let skipped: [Item]?

    /// One line on the run; nil before the first one.
    func line(hideNames: Bool) -> String? {
        guard let r = run else { return nil }
        let sum = L("\(r.fixed ?? 0) fixed in \(r.prs?.count ?? 0) PRs, \(r.dismissed ?? 0) no bug, \(r.skipped ?? 0) skipped",
                    "\(r.fixed ?? 0) behoben in \(r.prs?.count ?? 0) PRs, \(r.dismissed ?? 0) kein Bug, \(r.skipped ?? 0) übersprungen")
        if running == true {
            guard r.step == "fix" else { return L("Scanning the new commits …", "Prüfe die neuen Commits …") }
            let name = hideNames ? "" : (r.repo.map { " \($0)" } ?? "")
            return L("Fixing\(name) – repo \((r.done ?? 0) + 1) of \(r.total ?? 0) · ", "Behebe\(name) – Repo \((r.done ?? 0) + 1) von \(r.total ?? 0) · ") + sum
        }
        switch r.step {
        case "no-claude": return L("Stopped early, Claude gives no answer (usage limit or sign-in): ", "Vorzeitig beendet, Claude antwortet nicht (Limit oder Anmeldung): ") + sum
        case "done": return L("Last run: ", "Letzter Lauf: ") + sum
        default: return L("Last run, stopped: ", "Letzter Lauf, abgebrochen: ") + sum
        }
    }
}

struct CodexFixAllBar: View {
    /// Open findings in the list; at 0 the button still scans the new commits.
    let open: Int
    /// Called when a run got further, so the figures above follow.
    let changed: () async -> Void
    @State private var status: CodexFixAllStatus?
    @State private var busy = false
    @State private var failed: String?
    @State private var showItems = false

    private var running: Bool { status?.running == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                if running {
                    ProgressView().controlSize(.small).accessibilityLabel(L("Running", "Läuft"))
                    Button(L("Stop", "Stoppen")) { call(["stop"]) }.disabled(busy)
                } else {
                    Button(open > 0 ? L("Fix all (\(open))", "Alles beheben (\(open))") : L("Scan and fix all", "Alles prüfen und beheben")) { call([]) }
                        .buttonStyle(.borderedProminent).disabled(busy || status == nil)
                        .help(L("Scans the new commits, then Claude on this Mac works through all open Codex findings, one fix pull request per repo. Uses your Claude plan. Deploys nothing.",
                                "Prüft die neuen Commits, dann arbeitet Claude auf diesem Mac alle offenen Codex-Funde ab, ein Fix-PR je Repo. Nutzt dein Claude-Abo. Deployt nichts."))
                }
                if let line = status?.line(hideNames: Demo.on) { Text(line).font(.callout).lineLimit(1).truncationMode(.middle).help(line) }
                Spacer()
                if !Demo.on, !items.isEmpty {
                    Button(L("Details", "Details")) { showItems = true }
                        .popover(isPresented: $showItems) { itemList }
                }
                Toggle(L("After every scheduled scan", "Nach jeder geplanten Prüfung"), isOn: Binding(
                    get: { status?.auto == true }, set: { call(["auto", $0 ? "on" : "off"]) }
                )).disabled(busy || status == nil)
            }
            if let failed { Text(failed).font(.caption).foregroundStyle(Color.dangerText).textSelection(.enabled) }
            Text(L("Codex findings only. A secret hit cannot be fixed by a commit: replace the key where it was issued.",
                   "Nur Codex-Funde. Einen Secret-Treffer behebt kein Commit: den Schlüssel dort ersetzen, wo er ausgestellt wurde."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .task {
            while !Task.isCancelled {
                await read()
                try? await Task.sleep(nanoseconds: (running ? 5 : 60) * 1_000_000_000)
            }
        }
    }

    /// What needs a look: errors, what Claude skipped and what it called no bug, each with the reason.
    private var items: [String] {
        (status?.run?.errors ?? []).map { L("Error", "Fehler") + " · \($0.repo ?? "?"): \($0.error ?? "")" }
            + (status?.skipped ?? []).map { L("Skipped", "Übersprungen") + " · \($0.file ?? "?") – \($0.title ?? ""): \($0.reason ?? "")" }
            + (status?.notABug ?? []).map { L("No bug", "Kein Bug") + " · \($0.file ?? "?") – \($0.title ?? ""): \($0.reason ?? "")" }
    }

    private var itemList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, t in Text(LogTools.maskSecrets(t)).font(.caption) }
            }
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }
        .frame(width: 560, height: 360)
    }

    private func read() async {
        guard let s = try? await Tool.json(["codex", "fix-all", "status", "--json"], as: CodexFixAllStatus.self, timeout: 30) else { return }
        let before = status
        status = s
        if let before, before.run?.done != s.run?.done || before.running != s.running { await changed() }
    }

    private func call(_ args: [String]) {
        busy = true
        Task {
            defer { busy = false }
            do {
                _ = try await Tool.run(["codex", "fix-all"] + args, timeout: 60)
                failed = nil
            } catch {
                failed = (error as? ToolError)?.message ?? error.localizedDescription
            }
            await read()
        }
    }
}
