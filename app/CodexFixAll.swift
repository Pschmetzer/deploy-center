// Deploy Center — the "Fix all" bar of the Info Center: starts `deploys codex fix-all` (scan, then Claude on this Mac
// works through the open Codex findings, one fix pull request per repo), shows how far it is and stops it. The work runs
// outside the app (lib/x-codexfixall.sh), so closing the window or the app does not end it.

import SwiftUI

/// `deploys codex fix-all status --json`.
struct CodexFixAllStatus: Decodable, Sendable {
    struct Problem: Decodable, Sendable { let repo: String?; let error: String? }
    struct Run: Decodable, Sendable {
        let at: Double?; let end: Double?; let waiting: Bool?
        let step: String?; let repo: String?; let done: Int?; let total: Int?
        let fixed: Int?; let dismissed: Int?; let skipped: Int?; let prs: [String]?; let errors: [Problem]?
    }
    struct Item: Decodable, Sendable { let file: String?; let title: String?; let reason: String?; let thisRun: Bool? }
    struct Scan: Decodable, Sendable { let repo: String?; let done: Int?; let total: Int? }
    let running: Bool?
    /// Is a scan scheduled at all? Without one `auto` starts nothing.
    let scheduled: Bool?
    /// The usage limit's message, when it ended the newest scan.
    let limit: String?
    /// The repo Codex is reading right now.
    let scan: Scan?
    let auto: Bool?
    let run: Run?
    let notABug: [Item]?
    let skipped: [Item]?

    /// 0 to 1 within the phase that runs (scanning, then fixing).
    var fraction: Double? {
        guard running == true else { return nil }
        let (d, t) = run?.step == "fix" ? (run?.done, run?.total) : (scan?.done, scan?.total)
        guard let d, let t, t > 0 else { return nil }
        return min(1, Double(d) / Double(t))
    }
    /// How long it has been going, and what is left at this pace. `started` is when this phase was first seen.
    static func time(since at: Double?, fraction: Double?, started: Date?, now: Date = Date()) -> String? {
        guard let at else { return nil }
        func words(_ s: Double) -> String { let m = max(1, Int(s / 60)); return m < 60 ? "\(m) min" : L("\(m / 60) h \(m % 60) min", "\(m / 60) Std. \(m % 60) min") }
        var t = words(now.timeIntervalSince1970 - at)
        if let f = fraction, f > 0.1, f < 1, let started { t += L(", about \(words(now.timeIntervalSince(started) * (1 - f) / f)) left in this phase", ", noch etwa \(words(now.timeIntervalSince(started) * (1 - f) / f)) in dieser Phase") }
        return t
    }

    /// One line on the run; nil before the first one.
    func line(hideNames: Bool) -> String? {
        guard let r = run else { return nil }
        let sum = L("\(r.fixed ?? 0) fixed in \(r.prs?.count ?? 0) PRs, \(r.dismissed ?? 0) no bug, \(r.skipped ?? 0) skipped",
                    "\(r.fixed ?? 0) behoben in \(r.prs?.count ?? 0) PRs, \(r.dismissed ?? 0) kein Bug, \(r.skipped ?? 0) übersprungen")
        if running == true {
            let name = hideNames ? "" : ((r.step == "fix" ? r.repo : scan?.repo).map { " \($0)" } ?? "")
            guard r.step == "fix" else {
                guard let s = scan, let total = s.total else { return L("Scanning the new commits …", "Prüfe die neuen Commits …") }
                return L("Scanning\(name) – repo \((s.done ?? 0) + 1) of \(total)", "Prüfe\(name) – Repo \((s.done ?? 0) + 1) von \(total)")
            }
            if r.waiting == true { return L("Waiting: this Mac is busy. ", "Wartet: Dieser Mac ist ausgelastet. ") + sum }
            return L("Fixing\(name) – repo \((r.done ?? 0) + 1) of \(r.total ?? 0) · ", "Behebe\(name) – Repo \((r.done ?? 0) + 1) von \(r.total ?? 0) · ") + sum
        }
        switch r.step {
        case "no-claude": return L("Stopped early, Claude gives no answer (usage limit or sign-in): ", "Vorzeitig beendet, Claude antwortet nicht (Limit oder Anmeldung): ") + sum
        case "done": return L("Last run: ", "Letzter Lauf: ") + sum
        default: return L("Last run, stopped: ", "Letzter Lauf, abgebrochen: ") + sum
        }
    }
}

/// "Go on then": waits for the end of Codex's limit for as long as the app runs, not only while the Info Center is open.
@MainActor final class CodexResume: ObservableObject {
    static let shared = CodexResume()
    @Published private(set) var at: Date?
    /// The start at that time did not work: shown where the offer was.
    @Published var failed: String?
    private var task: Task<Void, Never>?

    func schedule(_ when: Date) {
        cancel()
        at = when
        task = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(60, when.timeIntervalSinceNow + 60) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            at = nil
            do { _ = try await Tool.run(["codex", "fix-all"], timeout: 60) }
            catch { failed = (error as? ToolError)?.message ?? error.localizedDescription }
        }
    }
    func cancel() { task?.cancel(); task = nil; at = nil; failed = nil }
}

struct CodexFixAllBar: View {
    /// Open findings a fix pull request can reach; at 0 the button still scans the new commits.
    let open: Int
    /// Open findings in repos without push access or without a GitHub origin.
    let blocked: Int
    /// Repos those open findings are in: said before the start.
    let repos: Int
    /// The repo that is worked on, by its folder name.
    @Binding var current: String?
    /// Called when a run got further, with the repo that is done (nil: read them all, without GitHub).
    let changed: (String?) async -> Void
    /// When the current phase was first seen, for the time that is left.
    @State private var phase: (step: String, since: Date)?
    @State private var asking = false
    @ObservedObject private var resume = CodexResume.shared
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
                    Button(L("Stop", "Stoppen")) { call(["codex", "fix-all", "stop"]) }.disabled(busy)
                        .help(L("What is finished still becomes a pull request.", "Was fertig ist, wird noch ein Pull Request."))
                    if status?.run?.step == "fix" { Button(L("Stop after this repo", "Nach diesem Repo stoppen")) { call(["codex", "fix-all", "stop", "--after-repo"]) }.disabled(busy) }
                    if let f = status?.fraction { ProgressView(value: f).frame(width: 120).accessibilityLabel(L("Progress", "Fortschritt")) }
                } else {
                    Button(open > 0 ? L("Fix all (\(open))", "Alles beheben (\(open))") : L("Scan and fix all", "Alles prüfen und beheben")) { asking = true }
                        .buttonStyle(.borderedProminent).disabled(busy || status == nil)
                        .help(L("Scans the new commits, then Claude on this Mac works through all open Codex findings, one fix pull request per repo. Uses your Claude plan. Deploys nothing.",
                                "Prüft die neuen Commits, dann arbeitet Claude auf diesem Mac alle offenen Codex-Funde ab, ein Fix-PR je Repo. Nutzt dein Claude-Abo. Deployt nichts."))
                        .confirmationDialog(L("Scan and fix all?", "Alles prüfen und beheben?"), isPresented: $asking) {
                            Button(L("Start", "Starten")) { call(["codex", "fix-all"]) }
                        } message: { Text(plan) }
                }
                if let line = status?.line(hideNames: Demo.on) { Text(line).font(.callout).lineLimit(1).truncationMode(.middle).help(line) }
                if running, let t = CodexFixAllStatus.time(since: status?.run?.at, fraction: status?.fraction, started: phase?.since) { Text(t).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if !running, !Demo.on, let prs = status?.run?.prs, !prs.isEmpty {
                    Menu(L("Pull requests (\(prs.count))", "Pull Requests (\(prs.count))")) {
                        ForEach(prs, id: \.self) { p in Button(p.replacingOccurrences(of: "https://github.com/", with: "")) { if let u = URL(string: p) { SafeLink.open(u) } } }
                    }.fixedSize()
                }
                Spacer()
                if !Demo.on, !(items.isEmpty && earlier.isEmpty) {
                    Button(L("Details", "Details")) { showItems = true }
                        .popover(isPresented: $showItems) { itemList }
                }
                Toggle(L("After every scheduled scan", "Nach jeder geplanten Prüfung"), isOn: Binding(
                    get: { status?.auto == true }, set: { call(["codex", "fix-all", "auto", $0 ? "on" : "off"]) }
                )).disabled(busy || status == nil)
            }
            if status?.auto == true, status?.scheduled == false {
                HStack(spacing: 8) {
                    Text(L("No scan is scheduled, so nothing starts by itself.", "Es ist keine Prüfung geplant, also startet nichts von selbst.")).font(.caption).foregroundStyle(Color.warningText)
                    Button(L("Scan every day at 06:00", "Täglich um 06:00 prüfen")) { call(["codex", "schedule", "on"]) }.controlSize(.small).disabled(busy)
                }
            }
            if let at = resume.at {
                HStack(spacing: 8) {
                    Text(L("Goes on at \(uiTime(at)), while the app is open.", "Macht um \(uiTime(at)) weiter, solange die App offen ist.")).font(.caption)
                    Button(L("Cancel", "Abbrechen")) { resume.cancel() }.controlSize(.small)
                }
            } else if !running, let at = limitEnds {
                HStack(spacing: 8) {
                    Text(L("Codex is at its usage limit until \(uiTime(at)).", "Codex ist bis \(uiTime(at)) am Limit.")).font(.caption).foregroundStyle(Color.warningText)
                    Button(L("Go on then", "Dann weitermachen")) { resume.schedule(at) }.controlSize(.small)
                }
            }
            if blocked > 0 {
                Text(L("\(blocked) more finding(s) are in repos without push access; no fix pull request is possible there.",
                       "\(blocked) weitere Funde liegen in Repos ohne Schreibrecht, dort ist kein Fix-PR möglich.")).font(.caption).foregroundStyle(.secondary)
            }
            if let failed = failed ?? resume.failed { Text(failed).font(.caption).foregroundStyle(Color.dangerText).textSelection(.enabled) }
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

    private var plan: String {
        L("Codex first reads the new commits. Then Claude works on \(open) open finding(s) in \(repos) repo(s) and opens one pull request per repo. \(blocked) in repos without push access are left out. Nothing is deployed.",
          "Codex liest zuerst die neuen Commits. Dann bearbeitet Claude \(open) offene Funde in \(repos) Repos und öffnet je Repo einen Pull Request. \(blocked) in Repos ohne Schreibrecht bleiben außen vor. Deployt wird nichts.")
    }
    private var limitEnds: Date? { (status?.run?.errors ?? []).compactMap { InfoText.resumeAt($0.error) }.first ?? InfoText.resumeAt(status?.limit) }

    /// What needs a look: errors, what Claude skipped and what it called no bug, each with the reason.
    private var items: [String] { (status?.run?.errors ?? []).map { L("Error", "Fehler") + " · \($0.repo ?? "?"): \($0.error ?? "")" } + settled(thisRun: true) }
    private var earlier: [String] { settled(thisRun: false) }
    private func settled(thisRun: Bool) -> [String] {
        func rows(_ head: String, _ all: [CodexFixAllStatus.Item]?) -> [String] {
            (all ?? []).filter { ($0.thisRun ?? true) == thisRun }.map { "\(head) · \($0.file ?? "?") – \($0.title ?? ""): \($0.reason ?? "")" }
        }
        return rows(L("Skipped", "Übersprungen"), status?.skipped) + rows(L("No bug", "Kein Bug"), status?.notABug)
    }

    private var itemList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                Text(L("This run", "Dieser Lauf")).font(.callout.weight(.semibold))
                if items.isEmpty { Text(L("Nothing that needs a look.", "Nichts, was einen Blick braucht.")).font(.caption).foregroundStyle(.secondary) }
                ForEach(Array(items.enumerated()), id: \.offset) { _, t in Text(LogTools.maskSecrets(t)).font(.caption) }
                if !earlier.isEmpty {
                    Text(L("Earlier runs (\(earlier.count))", "Frühere Läufe (\(earlier.count))")).font(.callout.weight(.semibold)).padding(.top, 6)
                    ForEach(Array(earlier.enumerated()), id: \.offset) { _, t in Text(LogTools.maskSecrets(t)).font(.caption) }
                }
            }
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }
        .frame(width: 560, height: 360)
    }

    private func read() async {
        guard let s = try? await Tool.json(["codex", "fix-all", "status", "--json"], as: CodexFixAllStatus.self, timeout: 30) else { return }
        let before = status
        status = s
        current = s.running == true ? (s.run?.step == "fix" ? s.run?.repo : s.scan?.repo) : nil
        let step = s.running == true ? (s.run?.step ?? "") : ""
        if step.isEmpty { phase = nil } else if phase?.step != step { phase = (step, Date()) }
        // Not awaited: Stop and the progress must not wait for it. A scan that got one repo further shows its findings at once.
        if let before, before.run?.done != s.run?.done || before.running != s.running || before.scan?.done != s.scan?.done { Task { await changed(nil) } }
    }

    private func call(_ args: [String]) {
        busy = true
        Task {
            defer { busy = false }
            do {
                _ = try await Tool.run(args, timeout: 60)
                failed = nil
                resume.failed = nil   // what was done since clears the report of a later start that failed
            } catch {
                failed = (error as? ToolError)?.message ?? error.localizedDescription
            }
            await read()
        }
    }
}
