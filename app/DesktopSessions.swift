// Deploy Center — The Claude desktop app's Code sessions, for every account signed in on this Mac: how many are done
// (every pull request merged or closed, nothing running, nobody asked) but still open. The figures come from
// `deploys desktop-sessions --json` (lib/desktopsessions.sh). Read-only: archiving is the Claude app's own job, through
// its setting "Auto-archive sessions when their pull request closes" (Settings → Claude Code), once per account. Its
// session files are private app state and are never written from here. Notifications only for what is new.
// Stopped sessions (usage limit, API error, a turn cut off) are listed with an "Open in Claude" button; nothing resumes
// them from here, because no supported way to continue a desktop session exists outside the app.

import AppKit
import SwiftUI

struct DesktopSessionsSnapshot: Decodable, Equatable {
    struct Totals: Decodable, Equatable { let accounts: Int; let open: Int; let done: Int; let waiting: Int; let running: Int; let stopped: Int; let closable: Int?; let accountsWithDone: Int }
    struct Candidate: Decodable, Equatable { let account: String; let title: String; let folder: String; let live: Bool; let pids: [Int]; var id: String? = nil }
    struct PR: Decodable, Equatable { let state: String; let number: Int? }
    struct Session: Decodable, Equatable, Identifiable {
        let id: String
        let title: String
        let folder: String
        let state: String
        let idleHours: Int?
        let prs: [PR]
        /// stopped: limit, error or cut (a turn that ended without an answer); stopKey is the last transcript entry.
        let stopReason: String?
        let stopKey: String?
        let stopNote: String?
        let openUrl: String
        /// For the board (SessionBoard.swift): the CLI session ids behind it, its folder, branch and last activity.
        var cli: [String]? = nil
        var cwd: String? = nil
        var branch: String? = nil
        var lastActivity: Double? = nil
    }
    struct Account: Decodable, Equatable, Identifiable {
        let id: String
        let label: String
        let active: Bool
        let open: Int
        let done: Int
        let waiting: Int
        let running: Int
        let stopped: Int
        let sessions: [Session]
    }
    /// Every Claude account seen on this Mac, with the auto-archive settings Deploy Center saw while it was signed in.
    struct ClaudeAccount: Decodable, Equatable, Identifiable {
        struct AutoArchive: Decodable, Equatable { let onPrClose: Bool; let inactiveDays: Int; let seenAt: Int? }
        let id: String
        let label: String
        let active: Bool
        let autoArchive: AutoArchive?
        struct Settings: Decodable, Equatable { let remoteControl: Bool; let keepAwake: Bool; let scheduledTasks: Bool }
        let settings: Settings?
        let bypassAllowed: Bool?
    }
    let totals: Totals
    let accounts: [Account]
    let idleHours: Int?
    let candidates: [Candidate]?
    let claudeAccounts: [ClaudeAccount]?
}

enum DesktopSessionsText {
    /// "Done, still open: 14 across 5 accounts"
    static func summary(_ s: DesktopSessionsSnapshot) -> String {
        let n = s.totals.accounts, st = s.totals.stopped
        return L("Done, still open: \(s.totals.done) across \(n) \(n == 1 ? "account" : "accounts")",
                 "Fertig, noch offen: \(s.totals.done) in \(n) \(n == 1 ? "Konto" : "Konten")")
            + (st > 0 ? L(" · \(st) stopped", " · \(st) stehen geblieben") : "")
    }

    static func account(_ a: DesktopSessionsSnapshot.Account) -> String {
        let me = a.active ? L(" (signed in)", " (angemeldet)") : ""
        return L("\(Demo.mask(a.label))\(me): \(a.done) done, \(a.waiting) waiting on you, \(a.stopped) stopped, \(a.open) open",
                 "\(Demo.mask(a.label))\(me): \(a.done) fertig, \(a.waiting) warten auf dich, \(a.stopped) stehen geblieben, \(a.open) offen")
    }

    static func name(_ s: DesktopSessionsSnapshot.Session) -> String {
        Demo.mask(s.title.isEmpty ? s.folder : s.title)
    }

    /// The project a session works in (IDEEN-NACHTRAG 42): the last folder name; for a worktree
    /// (`…/shop/.claude/worktrees/x`) the folder it belongs to; "?" without a folder.
    nonisolated static func project(_ folder: String) -> String {
        let parts = folder.split(separator: "/").map(String.init)
        if let i = parts.firstIndex(of: ".claude"), i > 0 { return parts[i - 1] }
        return parts.last ?? "?"
    }

    /// The finished sessions per project, the project with most sessions first, then by name; sessions keep their order.
    nonisolated static func byProject(_ sessions: [DesktopSessionsSnapshot.Session]) -> [(project: String, sessions: [DesktopSessionsSnapshot.Session])] {
        var order: [String] = [], by: [String: [DesktopSessionsSnapshot.Session]] = [:]
        for x in sessions {
            let p = project(x.folder)
            if by[p] == nil { order.append(p) }
            by[p, default: []].append(x)
        }
        return order.map { (project: $0, sessions: by[$0] ?? []) }
            .sorted { $0.sessions.count != $1.sessions.count ? $0.sessions.count > $1.sessions.count : $0.project.localizedCaseInsensitiveCompare($1.project) == .orderedAscending }
    }

    static func prs(_ s: DesktopSessionsSnapshot.Session) -> String {
        s.prs.map { "#\($0.number.map(String.init) ?? "?")" }.joined(separator: ", ")
    }

    /// "limit (resets Dec 1 at 11am)", "API error", "cut off"
    static func reason(_ s: DesktopSessionsSnapshot.Session) -> String {
        switch s.stopReason {
        case "limit"?: return L("usage limit", "Nutzungslimit") + (s.stopNote.map { " (\($0))" } ?? "")
        case "error"?: return L("API error", "API-Fehler")
        default: return L("cut off mid-turn", "mitten im Schritt abgebrochen")
        }
    }

    /// Claude opens only sessions of the account signed in now; for any other it does nothing at all. So for those
    /// say which account to switch to instead of sending a link that is silently dropped.
    @MainActor static func open(_ s: DesktopSessionsSnapshot.Session, in a: DesktopSessionsSnapshot.Account) {
        guard a.active else { otherAccount(name(s), a.label); return }
        if let u = URL(string: s.openUrl), u.scheme == "claude" { NSWorkspace.shared.open(u) }
    }

    /// The account to switch to for a session known only by its account id; nil when Claude opens it: its account is
    /// the one signed in, or the list cannot tell (not read yet, no account marked as signed in).
    static func accountToSwitchTo(_ id: String?, in list: [DesktopSessionsSnapshot.ClaudeAccount]) -> String? {
        guard let a = list.first(where: { $0.id == id }), !a.active, list.contains(where: \.active) else { return nil }
        return a.label
    }

    /// `name` is ready for the screen (masked in demo mode).
    @MainActor static func otherAccount(_ name: String, _ label: String) {
        let n = NSAlert()
        n.messageText = L("Signed in to another account", "Anderes Konto angemeldet")
        n.informativeText = L("“\(name)” belongs to \(Demo.mask(label)). Claude only opens sessions of the account that is signed in. Switch to that account in Claude (profile, bottom left), then click again.",
                              "„\(name)“ gehört zu \(Demo.mask(label)). Claude öffnet nur Sitzungen des angemeldeten Kontos. In Claude zu diesem Konto wechseln (Profil unten links), dann noch einmal klicken.")
        NSApp.activate(ignoringOtherApps: true)
        n.runModal()
    }

    /// Done or PR-less sessions idle for the threshold (default 4 h) that still have a process: what "End finished sessions" ends.
    static func closable(_ s: DesktopSessionsSnapshot) -> [DesktopSessionsSnapshot.Candidate] { (s.candidates ?? []).filter { $0.live } }

    /// The sessions the "End" question names, at most 12, each with its folder and account; the rest is counted.
    static func closeList(_ list: [DesktopSessionsSnapshot.Candidate]) -> String {
        var lines = list.prefix(12).map { c -> String in
            let folder = c.title.isEmpty || c.folder.isEmpty ? "" : " – " + Demo.mask((c.folder as NSString).lastPathComponent)
            return "• " + Demo.mask(c.title.isEmpty ? c.folder : c.title) + folder + " (" + Demo.mask(c.account) + ")"
        }
        if list.count > 12 { lines.append(L("… and \(list.count - 12) more", "… und \(list.count - 12) weitere")) }
        return lines.joined(separator: "\n")
    }

    /// "3 sessions ended, 1 not": `left` nil = the list could not be read again.
    static func closeResult(asked: Int, left: Int?, failed: Bool) -> String {
        guard let left else {
            return failed ? L("Ending the sessions failed", "Das Beenden der Sitzungen ist fehlgeschlagen")
                          : L("Sessions ended (the list could not be read again)", "Sitzungen beendet (die Liste ließ sich nicht neu lesen)")
        }
        let ended = max(asked - left, 0)
        let head = L("\(ended) \(ended == 1 ? "session" : "sessions") ended", "\(ended) \(ended == 1 ? "Sitzung" : "Sitzungen") beendet")
        return left == 0 ? head : head + L(", \(left) not", ", \(left) nicht")
    }

    static func more(_ n: Int) -> String { L("   … and \(n) more", "   … und \(n) weitere") }

    static let hint = L("Archiving is done by the Claude app: turn on “Auto-archive sessions when their pull request closes” (Settings → Claude Code) in this account.",
                        "Das Archivieren macht die Claude-App: in diesem Konto „Auto-archive sessions when their pull request closes“ einschalten (Einstellungen → Claude Code).")
}

@MainActor
final class DesktopSessionsMonitor: ObservableObject {
    static let shared = DesktopSessionsMonitor()
    @Published private(set) var snapshot: DesktopSessionsSnapshot?
    /// Since when the list could not be read (set with the third failed read in a row, which empties `snapshot`).
    @Published private(set) var lostSince: Date?
    /// The latest read failed (the board says so before there is anything old to drop).
    @Published private(set) var lastFailed = false
    private var task: Task<Void, Never>?
    private let seenKey = "desktopSessionsSeen"
    /// Notifications for stopped sessions are opt-in (the switch in the menu).
    static let stoppedKey = "desktopSessionsStoppedNotify"

    /// Every five minutes (less often per PollPace) while the Claude Code line is switched on (the same switch as app/LocalSessions.swift).
    func start() {
        guard task == nil else { return }
        // The sleeping loop does not notice that the Mac slept: read again right after it wakes.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                // Five minutes, longer on battery in the background or under load (PollPace).
                let f = await MainActor.run { PollPace.now }
                try? await Task.sleep(nanoseconds: 300_000_000_000 * UInt64(f))
            }
        }
    }

    /// End the processes of the finished, idle sessions: only from a click, after the person said yes. It never writes the
    /// app's session files and never archives; that stays with the Claude app.
    func closeFinished() async {
        guard let s = snapshot else { return }
        let list = DesktopSessionsText.closable(s)
        guard !list.isEmpty else { return }
        let a = NSAlert()
        a.messageText = list.count == 1 ? L("End the finished session?", "Die fertige Sitzung beenden?")
            : L("End \(list.count) finished sessions?", "\(list.count) fertige Sitzungen beenden?")
        a.informativeText = DesktopSessionsText.closeList(list)
            + L("\n\nOnly the sessions' processes end (this frees memory). Archiving stays with the Claude app.",
                "\n\nNur die Prozesse der Sitzungen werden beendet (das spart Arbeitsspeicher). Archivieren bleibt Sache der Claude-App.")
        // The safe answer is the default (Return).
        a.addButton(withTitle: L("Keep them", "Behalten"))
        a.addButton(withTitle: L("End sessions", "Sitzungen beenden")).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        var failure: String?
        do { _ = try await Tool.run(["desktop-sessions", "close", "--idle-hours", String(s.idleHours ?? 4), "--yes"], timeout: 60) }
        catch { failure = (error as? ToolError)?.message ?? error.localizedDescription }
        await refresh()
        // What is left of the asked sessions, read again: unknown when the second look failed.
        let asked = Set(list.compactMap(\.id))
        let left = snapshot.map { now in DesktopSessionsText.closable(now).filter { $0.id.map(asked.contains) ?? false }.count }
        let done = NSAlert()
        done.messageText = DesktopSessionsText.closeResult(asked: list.count, left: left, failed: failure != nil)
        if let e = failure { done.informativeText = Demo.mask(e); done.alertStyle = .warning }
        NSApp.activate(ignoringOtherApps: true)
        done.runModal()
    }

    private var failures = 0

    func refresh() async {
        guard UserDefaults.standard.object(forKey: LocalSessionsMonitor.key) as? Bool ?? true else { return }
        do {
            let s = try await Tool.json(["desktop-sessions", "--json"], as: DesktopSessionsSnapshot.self, timeout: 60)
            if s != snapshot { snapshot = s }
            failures = 0; lostSince = nil; lastFailed = false
            tell(s)
        } catch {
            // One failed read keeps what is shown (no flicker); after three in a row it is too old to show.
            failures += 1
            lastFailed = true
            if failures >= 3, snapshot != nil { snapshot = nil; lostSince = Date() }
        }
    }

    /// One notification per session that newly became done or newly waits on you. The first look is the silent
    /// baseline, so a fresh install does not announce everything that is already there.
    private func tell(_ s: DesktopSessionsSnapshot) {
        var stoppedNow = 0, doneNow = 0, waitingNow = 0
        let d = UserDefaults.standard
        let first = d.object(forKey: seenKey) == nil
        var seen = Set(d.stringArray(forKey: seenKey) ?? [])
        var live = Set<String>()
        for a in s.accounts {
            for x in a.sessions where x.state == "done" || x.state == "waiting" || x.state == "stopped" {
                // A stopped session is told once per stop point: a new stop after it ran again is news again.
                let key = x.state == "stopped" ? "stopped:\(x.id):\(x.stopKey ?? "")" : "\(x.state):\(x.id)"
                live.insert(key)
                guard !seen.contains(key) else { continue }
                let tells = !first && d.object(forKey: "sessionNotifications") as? Bool ?? true && (x.state != "stopped" || d.bool(forKey: Self.stoppedKey))
                // Held back (quiet hours, a Focus): not marked, so a later look tells it.
                if tells && Notify.held(d) { continue }
                seen.insert(key)
                guard tells else { continue }
                if x.state == "stopped" {
                    stoppedNow += 1
                    // Never dropped: past three in one look, the rest is one summary.
                    if stoppedNow > 3 { continue }
                    Notify.remind(L("A session stopped", "Eine Sitzung ist stehen geblieben"),
                                  L("\(DesktopSessionsText.name(x)) (\(Demo.mask(a.label))): \(DesktopSessionsText.reason(x)). Open it in Claude to continue.",
                                    "\(DesktopSessionsText.name(x)) (\(Demo.mask(a.label))): \(DesktopSessionsText.reason(x)). In Claude öffnen, um weiterzumachen."),
                                  id: "desktop-session-" + key)
                } else if x.state == "done" {
                    doneNow += 1
                    // Never dropped: past three in one look, the rest is one summary.
                    if doneNow > 3 { continue }
                    Notify.remind(L("Session done, still open", "Sitzung fertig, noch offen"),
                                  L("\(DesktopSessionsText.name(x)) (\(Demo.mask(a.label))): \(DesktopSessionsText.prs(x)) merged or closed. The Claude app can archive it.",
                                    "\(DesktopSessionsText.name(x)) (\(Demo.mask(a.label))): \(DesktopSessionsText.prs(x)) gemergt oder geschlossen. Die Claude-App kann sie archivieren."),
                                  id: "desktop-session-" + key)
                } else {
                    waitingNow += 1
                    if waitingNow > 3 { continue }
                    Notify.remind(L("A session waits on you", "Eine Sitzung wartet auf dich"),
                                  "\(DesktopSessionsText.name(x)) (\(Demo.mask(a.label)))", id: "desktop-session-" + key)
                }
            }
        }
        // Only keys still shown are kept, so the memory does not grow without end.
        if stoppedNow > 3 {
            Notify.remind(L("More sessions stopped", "Weitere Sitzungen stehen"), stoppedNow - 3 == 1 ? L("1 more session stopped.", "1 weitere Sitzung ist stehen geblieben.") : L("\(stoppedNow - 3) more sessions stopped.", "\(stoppedNow - 3) weitere Sitzungen sind stehen geblieben."), id: "desktop-sessions-more")
        }
        if doneNow > 3 {
            Notify.remind(L("More sessions done", "Weitere Sitzungen fertig"), doneNow - 3 == 1 ? L("1 more session is done and still open.", "1 weitere Sitzung ist fertig und noch offen.") : L("\(doneNow - 3) more sessions are done and still open.", "\(doneNow - 3) weitere Sitzungen sind fertig und noch offen."), id: "desktop-sessions-done-more")
        }
        if waitingNow > 3 {
            Notify.remind(L("More sessions wait on you", "Weitere Sitzungen warten auf dich"), waitingNow - 3 == 1 ? L("1 more session waits on you.", "1 weitere Sitzung wartet auf dich.") : L("\(waitingNow - 3) more sessions wait on you.", "\(waitingNow - 3) weitere Sitzungen warten auf dich."), id: "desktop-sessions-waiting-more")
        }
        // A session missing from one scan keeps its "already told": only after two scans in a row is it forgotten.
        let missingKey = seenKey + "Missing"
        let before = Set(d.array(forKey: missingKey) as? [String] ?? [])
        let missing = seen.subtracting(live).subtracting(before)
        d.set(Array(missing), forKey: missingKey)
        d.set(Array(seen.intersection(live).union(missing)), forKey: seenKey)
    }

}

/// The switch for keeping idle sessions going: ~/.config/deploys/nudge.json {"enabled": …}, on when missing.
/// Deploy Center only stores it; the user's own scheduled task that nudges idle sessions reads it.
enum NudgeSetting {
    static var url: URL {
        QuitApps.configDir.appendingPathComponent("nudge.json")
    }
    static var enabled: Bool {
        get {
            guard let d = try? Data(contentsOf: url),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return true }
            return (o["enabled"] as? Bool) ?? true
        }
        set { _ = save(newValue) }
    }
    /// Sets `enabled`, keeps the file's other keys; false when it could not be written (or is not readable JSON).
    @discardableResult static func save(_ on: Bool) -> Bool {
            var o: [String: Any] = [:]
            if FileManager.default.fileExists(atPath: url.path) {
                guard let d = try? Data(contentsOf: url),
                      let x = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
                o = x
            }
            o["enabled"] = on
            return write(o)
    }
    /// `nudge due` notes `lastRun`; without it no task of the user has ever nudged, and the switch alone does nothing.
    static func everRun(_ o: [String: Any]) -> Bool { o["lastRun"] != nil }
    static var taskText: String {
        L("Run `deploys desktop-sessions nudge due`. It prints exactly “due” when it is time; on any other output (“not due: …”) stop here. Otherwise send “keep going” to each of my idle Claude sessions that still has open work.",
          "Führe `deploys desktop-sessions nudge due` aus. Es gibt genau „due“ aus, wenn es Zeit ist; bei jeder anderen Ausgabe („not due: …“) hör hier auf. Sonst schick jeder meiner untätigen Claude-Sitzungen mit offener Arbeit „weiter“.")
    }
    /// The interval and window the nudge task honours (`deploys desktop-sessions nudge due`): every 30 min, always, when missing.
    static var object: [String: Any] {
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return o
    }
    static var everyMin: Int { (object["everyMin"] as? NSNumber)?.intValue ?? 30 }
    static var window: String { "\(object["from"] as? String ?? "00:00")-\(object["to"] as? String ?? "24:00")" }
    /// Sets keys and keeps the others; false when the file is not readable JSON or could not be written.
    @discardableResult static func set(_ kv: [String: Any]) -> Bool {
            var o: [String: Any] = [:]
            if FileManager.default.fileExists(atPath: url.path) {
                guard let d = try? Data(contentsOf: url),
                      let x = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
                o = x
            }
            for (k, v) in kv { o[k] = v }
            return write(o)
    }
    private static func write(_ o: [String: Any]) -> Bool {
            guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]) else { return false }
            // 0600 like the other config files.
            return (try? PrivateFile.write(d, to: url)) != nil
    }
}

/// The idle threshold for finished sessions: `idleHours` in ~/.config/deploys/desktop-sessions.json (default 4), the same
/// file the CLI and the MCP server read. The other keys (labels, stoppedMin) are kept as they are.
enum IdleHoursSetting {
    static var url: URL {
        QuitApps.configDir.appendingPathComponent("desktop-sessions.json")
    }
    static func parse(_ o: [String: Any]?) -> Int {
        // Shown as saved: the CLI accepts more than 48, so a larger value is not clamped for display (only new picks are 1...48).
        let v = (o?["idleHours"] as? NSNumber)?.intValue ?? 4
        return max(v, 1)
    }
    static var current: Int {
        guard let d = try? Data(contentsOf: url) else { return 4 }
        return parse(try? JSONSerialization.jsonObject(with: d) as? [String: Any])
    }
    /// Reads the file, sets idleHours, writes it back; an unreadable file is left alone (false).
    @discardableResult static func save(_ hours: Int) -> Bool {
        var o: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: url.path) {
            guard let d = try? Data(contentsOf: url),
                  let x = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
            o = x
        }
        o["idleHours"] = max(hours, 1)
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]) else { return false }
        return (try? PrivateFile.write(d, to: url)) != nil
    }
}

/// Settings: after how many idle hours a finished session may be ended. Nothing runs by itself.
struct DesktopSessionsSettings: View {
    @State private var hours = IdleHoursSetting.current
    @State private var failed = false
    var body: some View {
        Section(L("Finished Claude sessions", "Fertige Claude-Sitzungen")) {
            Stepper(value: Binding(get: { hours }, set: {
                if IdleHoursSetting.save($0) {
                    hours = $0; failed = false
                    Task { await DesktopSessionsMonitor.shared.refresh() }
                } else { failed = true }
            }), in: 1...max(720, hours)) {
                Text(L("Ending finished sessions after \(hours) h idle", "Fertige Sitzungen beenden nach \(hours) Std. Leerlauf"))
            }
            Text(L("Used by the menu, deploys desktop-sessions and Claude. Sessions are only ended after you confirm; nothing runs on a timer.",
                   "Gilt für das Menü, deploys desktop-sessions und Claude. Sitzungen werden nur nach deiner Bestätigung beendet; nichts läuft automatisch."))
                .font(.caption).foregroundStyle(.secondary)
            if failed {
                Text(L("Could not save the setting; the value stays as it was.", "Die Einstellung konnte nicht gespeichert werden; der Wert bleibt unverändert."))
                    .font(.caption).foregroundStyle(Color.dangerText)
            }
        }
    }
}

/// The lines in the menu: one summary, and per account the done sessions with the archive hint.
struct DesktopSessionsMenuSection: View {
    /// The menu has no room for an error text, so a failed write says it in a window.
    @MainActor private static func notSaved() {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = L("Could not save the setting", "Einstellung nicht gespeichert")
        a.informativeText = L("nudge.json could not be written, or is not readable JSON. The value stays as it was.",
                              "nudge.json ließ sich nicht schreiben oder ist kein lesbares JSON. Der Wert bleibt unverändert.")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
    @ObservedObject var mon = DesktopSessionsMonitor.shared
    @AppStorage(DesktopSessionsMonitor.stoppedKey) private var stoppedNotify = false
    @State private var nudge = NudgeSetting.enabled
    @State private var nudgeEvery = NudgeSetting.everyMin
    @State private var nudgeWindow = NudgeSetting.window

    var body: some View {
        if mon.snapshot == nil, let since = mon.lostSince {
            // The list could not be read three times in a row: say so instead of showing nothing.
            Text(L("Claude sessions: data out of date since \(uiTime(since))", "Claude-Sitzungen: Daten veraltet seit \(uiTime(since))"))
        } else if let s = mon.snapshot, s.totals.accounts > 0 {
            Menu(DesktopSessionsText.summary(s)) {
                Text(L("Claude desktop sessions whose pull requests are all merged or closed, with nothing running.",
                       "Claude-Desktop-Sitzungen, deren Pull Requests alle gemergt oder geschlossen sind und in denen nichts läuft."))
                ForEach(s.accounts) { a in
                    Divider()
                    Text(DesktopSessionsText.account(a))
                    let finished = a.sessions.filter { $0.state == "done" }, stopped = a.sessions.filter { $0.state == "stopped" }
                    ForEach(finished.prefix(10)) { x in
                        Button("   " + DesktopSessionsText.name(x) + " – " + DesktopSessionsText.prs(x)) { DesktopSessionsText.open(x, in: a) }
                    }
                    if finished.count > 10 { Text(DesktopSessionsText.more(finished.count - 10)) }
                    ForEach(stopped.prefix(10)) { x in
                        Button(L("   Open in Claude: ", "   In Claude öffnen: ") + DesktopSessionsText.name(x) + " – " + DesktopSessionsText.reason(x)) {
                            DesktopSessionsText.open(x, in: a)
                        }
                    }
                    if stopped.count > 10 { Text(DesktopSessionsText.more(stopped.count - 10)) }
                    Text(DesktopSessionsText.hint).font(.caption)
                }
                let off = (s.claudeAccounts ?? []).filter { $0.autoArchive?.onPrClose == false }
                if !off.isEmpty {
                    Divider()
                    Text(L("Auto-archive after a PR merge is off in: ", "Auto-Archiv nach PR-Merge ist aus in: ") + off.map { Demo.mask($0.label) }.joined(separator: ", "))
                    Text(L("Claude → Settings → Claude Code → “Auto-archive sessions when their pull request closes”, in each of these accounts.",
                           "Claude → Einstellungen → Claude Code → „Auto-archive sessions when their pull request closes“, in jedem dieser Konten.")).font(.caption)
                }
                Divider()
                let n = DesktopSessionsText.closable(s).count
                Button(L("End finished sessions (\(n)) …", "Fertige Sitzungen beenden (\(n)) …")) {
                    Task { await mon.closeFinished() }
                }.disabled(n == 0)
                Toggle(L("Keep idle sessions going automatically", "Untätige Sitzungen automatisch weiterlaufen lassen"), isOn: Binding(
                    get: { nudge },
                    set: { if NudgeSetting.save($0) { nudge = $0 } else { Self.notSaved() } }))
                if nudge && !NudgeSetting.everRun(NudgeSetting.object) {
                    Text(L("  Nothing has nudged yet: this needs a scheduled task of yours.", "  Noch hat nichts angestupst: dafür braucht es eine eigene geplante Aufgabe."))
                    Button(L("  Copy the task text", "  Aufgabentext kopieren")) { Pasteboard.copy(NudgeSetting.taskText) }
                }
                Picker(L("  Every", "  Alle"), selection: Binding(
                    get: { nudgeEvery },
                    set: { if NudgeSetting.set(["everyMin": $0]) { nudgeEvery = $0 } else { Self.notSaved() } })) {
                    ForEach([15, 30, 45, 60, 120, 240], id: \.self) { m in
                        Text(m < 60 ? L("\(m) minutes", "\(m) Minuten") : L("\(m / 60) h", "\(m / 60) Std.")).tag(m)
                    }
                }.disabled(!nudge)
                Picker(L("  When", "  Wann"), selection: Binding(
                    get: { nudgeWindow },
                    set: { w in
                        let p = w.split(separator: "-").map(String.init)
                        if p.count == 2, NudgeSetting.set(["from": p[0], "to": p[1]]) { nudgeWindow = w } else { Self.notSaved() }
                    })) {
                    Text(L("Always", "Immer")).tag("00:00-24:00")
                    Text(L("Day 08–22", "Tagsüber 08–22")).tag("08:00-22:00")
                    Text(L("Night 22–08", "Nachts 22–08")).tag("22:00-08:00")
                    if !["00:00-24:00", "08:00-22:00", "22:00-08:00"].contains(nudgeWindow) { Text(nudgeWindow).tag(nudgeWindow) }
                }.disabled(!nudge)
                Toggle(L("Notify when a session stopped (limit, error, cut off)", "Melden, wenn eine Sitzung stehen bleibt (Limit, Fehler, Abbruch)"), isOn: $stoppedNotify)
                Text(L("Deploy Center ends a session's process only after you confirm and resumes nothing. Archiving: the Claude capsule in the main window queues it, Claude archives.", "Deploy Center beendet den Prozess einer Sitzung nur nach deiner Bestätigung und setzt nichts fort. Archivieren: die Claude-Kapsel im Hauptfenster merkt vor, Claude archiviert."))
            }
        }
    }
}
