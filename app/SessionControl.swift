// Deploy Center — Claude Code sessions on this Mac, with a hand on them: which ones work, wait or hang, the Bash call
// that runs and for how long, and three actions: a message (delivered at the session's next step; a waiting session takes
// none until the person types in its terminal), "stop and report",
// and ending a hung test. The figures come from `deploys control list --json` (lib/x-control.sh, fed by the option
// session_control of the Claude Code plugin deploy-center). Nothing here approves a permission prompt or changes a
// session's permission mode; ending a call asks first.

import AppKit
import SwiftUI

struct ControlCall: Decodable, Equatable {
    let pid: Int
    let ageS: Int
    let procs: Int?
    let command: String
}

struct ControlSession: Decodable, Equatable, Identifiable {
    struct Bash: Decodable, Equatable { let command: String; let since: Double? }
    let session: String
    let cwd: String
    let pid: Int?
    let state: String
    let lastAt: Double?
    let lastEvent: String?
    let lastTool: String?
    let bash: Bash?
    let alive: Bool?
    let calls: [ControlCall]
    let idleS: Int?
    let bashS: Int?
    let pending: Bool
    let reason: String?
    let stuck: Bool
    /// What the session waits for, from its Notification hook: `permission` (a question in its terminal) or input.
    /// Only shown; nothing here answers it (IDEEN-20).
    struct Asking: Decodable, Equatable { let kind: String?; let since: Double? }
    let asking: Asking?
    let askingS: Double?
    /// How long the oldest unread message waits; the Bash limit in minutes; CPU % and MB of the session and what runs under it.
    let pendingS: Double?
    let stuckAfterMin: Double?
    let cpu: Double?
    let mb: Double?
    /// When the session started and how many tool steps it took (IDEEN-21 2).
    let startedAt: Double?
    let tools: Double?
    /// Where the session runs (`CLAUDE_CODE_ENTRYPOINT`: cli, claude-vscode, claude-desktop, sdk-…), IDEEN-22 4.
    let entrypoint: String?
    /// The session's transcript file (IDEEN-22 8); shown in the Finder, and read for its first branch (SessionGit).
    let transcript: String?
    /// Since its turn ended (the Stop hook) and for how long: an idle reminder (Notification) does not move it.
    let waitingSince: Double?
    let waitingS: Double?
    /// `folder` of `list --json` (IDEEN-23 control 10); an older CLI has none, then the path's last part.
    let cliFolder: String?
    /// Tool calls that failed, counted by the hook; nil or 0: none.
    let failures: Double?
    /// The same error text or the same tool call several times within a few minutes (`control list`, lib/x-control.sh);
    /// nil when it does not turn in circles, or from an older CLI.
    struct Loop: Decodable, Equatable { let kind: String; let count: Int; let what: String }
    let loop: Loop?
    /// Read from the transcript while the window is open (SessionContext.swift).
    var context: SessionContext? = nil
    enum CodingKeys: String, CodingKey {
        case session, cwd, pid, state, lastAt, lastEvent, lastTool, bash, alive, calls, idleS, bashS, pending, reason, stuck
        case asking, askingS, pendingS, stuckAfterMin, cpu, mb, startedAt, tools, entrypoint, transcript, waitingSince, waitingS
        case cliFolder = "folder", failures, loop
    }
    var id: String { session }
    var folder: String {
        if let f = cliFolder, !f.isEmpty { return f }
        let last = URL(fileURLWithPath: cwd).lastPathComponent
        return last.isEmpty ? cwd : last
    }
    var live: Bool { state != "ended" && state != "gone" }
}

enum SessionControlText {
    /// A command as shown: secrets masked, and in demo mode paths, file names and links too.
    static func shownCommand(_ c: String, demo: Bool = Demo.on) -> String {
        Demo.command(LogTools.maskSecrets(c.replacingOccurrences(of: "\n", with: " ")), demo: demo)
    }

    /// Live sessions, the stuck ones first, then by folder.
    static func live(_ all: [ControlSession]) -> [ControlSession] {
        all.filter(\.live).sorted { ($0.stuck ? 0 : 1, $0.folder.lowercased(), $0.session) < ($1.stuck ? 0 : 1, $1.folder.lowercased(), $1.session) }
    }

    /// "6 failed" (IDEEN-23 control 10); nil with no failed tool call.
    static func failedText(_ s: ControlSession) -> String? {
        guard let n = s.failures.map({ Int($0) }), n > 0 else { return nil }
        return L("\(n) failed", "\(n) fehlgeschlagen")
    }

    /// The numbers of `deploys control count --json` over the live sessions (a permission question counts as asking,
    /// not as waiting), for the Mac widget (IDEEN-23 control 9).
    static func widgetCounts(_ all: [ControlSession]) -> (stuck: Int, asking: Int, waiting: Int) {
        let l = all.filter(\.live)
        func question(_ s: ControlSession) -> Bool { s.askingS != nil && s.asking?.kind == "permission" }
        return (l.filter(\.stuck).count, l.filter(question).count, l.filter { $0.waitingS != nil && !question($0) }.count)
    }

    /// "3 sessions · 2 h · 40 steps · 1 failed" for one folder of the history (IDEEN-23 control 11).
    static func historyText(_ r: ControlHistoryRow) -> String {
        var t = (r.sessions == 1 ? L("1 session", "1 Sitzung") : L("\(r.sessions) sessions", "\(r.sessions) Sitzungen"))
            + " · " + span(Int(r.runS))
            + " · " + (r.tools == 1 ? L("1 step", "1 Schritt") : L("\(Int(r.tools)) steps", "\(Int(r.tools)) Schritte"))
        if r.failures > 0 { t += " · " + L("\(Int(r.failures)) failed", "\(Int(r.failures)) fehlgeschlagen") }
        return t
    }

    /// All folders of the history added up (IDEEN-33 7).
    static func historyTotal(_ rows: [ControlHistoryRow]) -> ControlHistoryRow {
        ControlHistoryRow(folder: L("Total", "Summe"), sessions: rows.reduce(0) { $0 + $1.sessions }, runS: rows.reduce(0) { $0 + $1.runS },
                          tools: rows.reduce(0) { $0 + $1.tools }, failures: rows.reduce(0) { $0 + $1.failures })
    }
    /// The history as a Markdown list with the total last, for a ticket or a chat (IDEEN-33 7).
    static func historyMarkdown(_ rows: [ControlHistoryRow], demo: Bool) -> String {
        (rows.map { "- **\(demo ? Demo.mask($0.folder) : $0.folder)**: \(historyText($0))" }
            + ["- **\(L("Total", "Summe"))**: \(historyText(historyTotal(rows)))"]).joined(separator: "\n")
    }
    /// `deploys control history` for the chosen time (IDEEN-33 6): 0 is everything the history keeps.
    static func historyArgs(days: Int) -> [String] {
        ["control", "history", "--summary", "--json"] + (days > 0 ? ["--days", String(days)] : ["--last", "500"])
    }
    /// "Notifications quiet until 07:00" while the sessions' or the app's quiet hours hold them back (IDEEN-33 8).
    static func quietNote(_ d: UserDefaults = .standard, now: Date = Date(), calendar: Calendar = .current,
                          env: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let own = quietHours(d, env: env), app = (from: d.integer(forKey: "quietFrom"), to: d.integer(forKey: "quietTo"))
        let hour = calendar.component(.hour, from: now)
        let ends = [own, app].filter { Notify.quiet(hour: hour, from: $0.from, to: $0.to) }.map(\.to)
        // Both quiet: the one that ends later counts.
        guard let to = ends.max(by: { ($0 - hour + 24) % 24 < ($1 - hour + 24) % 24 }) else { return nil }
        let t = String(format: "%02d:00", to)
        return L("Notifications quiet until \(t)", "Mitteilungen still bis \(t)")
    }

    static let quietFromKey = "sessionControlQuietFrom", quietToKey = "sessionControlQuietTo"
    /// "22-7" as `DEPLOYS_CONTROL_QUIET` writes it; anything else is no quiet time.
    static func parseQuiet(_ s: String?) -> (from: Int, to: Int)? {
        let p = (s ?? "").split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 2, let a = Int(p[0]), let b = Int(p[1]), (0...23).contains(a), (0...23).contains(b), a != b else { return nil }
        return (a, b)
    }
    /// The quiet hours of the session notifications (IDEEN-23 control 12): the settings, and before they were ever
    /// touched `DEPLOYS_CONTROL_QUIET`. They come on top of the app's own quiet hours.
    static func quietHours(_ d: UserDefaults = .standard, env: [String: String] = ProcessInfo.processInfo.environment) -> (from: Int, to: Int) {
        if d.object(forKey: quietFromKey) == nil && d.object(forKey: quietToKey) == nil {
            return parseQuiet(env["DEPLOYS_CONTROL_QUIET"]) ?? (0, 0)
        }
        return (d.integer(forKey: quietFromKey), d.integer(forKey: quietToKey))
    }
    static func isQuiet(_ d: UserDefaults = .standard, now: Date = Date(), calendar: Calendar = .current,
                        env: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        let q = quietHours(d, env: env)
        return Notify.quiet(hour: calendar.component(.hour, from: now), from: q.from, to: q.to)
    }

    /// "5 min", "40 s", "2 h", "1 h 59 min", "3 d"
    static func span(_ s: Int) -> String {
        if s < 90 { return "\(s) s" }
        if s < 5400 { return "\(s / 60) min" }
        if s >= 86_400 { return L("\(s / 86_400) d", "\(s / 86_400) T") }
        let rest = s % 3600 / 60
        return rest == 0 ? "\(s / 3600) h" : "\(s / 3600) h \(rest) min"
    }

    static func state(_ s: ControlSession) -> String {
        switch s.state {
        case "working": return L("working", "arbeitet")
        case "waiting": return L("waiting", "wartet")
        default: return s.state
        }
    }

    /// "Bash 4 min: npm test" or nil when no call runs.
    static func bash(_ s: ControlSession) -> String? {
        guard let b = s.bash else { return nil }
        let cmd = shownCommand(b.command)
        let c = cmd.count > 90 ? String(cmd.prefix(90)) + "…" : cmd
        return "Bash \(span(s.bashS ?? 0)): " + c
    }

    /// "last step 3 min ago: Edit", while no Bash call runs (that line says more); nil without a time.
    static func lastStep(_ s: ControlSession) -> String? {
        guard s.bash == nil, let idle = s.idleS else { return nil }
        let base = L("last step \(span(max(0, idle))) ago", "letzter Schritt vor \(span(max(0, idle)))")
        guard let t = s.lastTool, !t.isEmpty else { return base }
        return base + ": " + t
    }

    /// The question before "Ask to stop": what the session is doing, and that nothing is ended by force.
    static func stopQuestion(_ s: ControlSession) -> (title: String, info: String) {
        let doing = bash(s) ?? lastStep(s) ?? state(s)
        let when = s.state == "waiting"
            ? L("The session is waiting and takes no step: the stop is only read once you type something in its terminal.",
                "Die Sitzung wartet und macht keinen Schritt: Der Stopp wird erst gelesen, wenn du in ihrem Terminal etwas eingibst.")
            : L("At its next step the session stops its work and reports what it has done. Nothing is ended by force.",
                "Beim nächsten Schritt hört die Sitzung mit der Arbeit auf und berichtet, was sie getan hat. Nichts wird gewaltsam beendet.")
        return (L("Ask “\(Demo.mask(s.folder))” to stop?", "„\(Demo.mask(s.folder))“ stoppen lassen?"),
                when + L("\nNow: \(doing)", "\nGerade: \(doing)"))
    }

    /// A waiting session is past its Stop hook: nothing hands it a message until the person types in its terminal.
    static var waitingNote: String {
        L("It is only read once you type something in its terminal.", "Wird erst gelesen, wenn du in ihrem Terminal etwas eingibst.")
    }

    /// The line after `deploys control send` took a message.
    static func sentDone(_ s: ControlSession) -> String {
        let name = Demo.mask(s.folder)
        guard s.state == "waiting" else {
            return L("Message sent to \(name); it arrives at the next step.", "Nachricht an \(name) gesendet; sie kommt beim nächsten Schritt an.")
        }
        return L("Queued for \(name). ", "Für \(name) vorgemerkt. ") + waitingNote
    }

    /// The line after "Ask to stop". A waiting session takes no step, so it does not read the stop yet; say so.
    static func stopDone(_ s: ControlSession) -> String {
        let name = Demo.mask(s.folder)
        guard s.state == "waiting" else { return L("\(name) was asked to stop and report.", "\(name) soll anhalten und berichten.") }
        return L("\(name) is waiting for input: the stop is queued, but it is only read once the session goes on (answer it in its terminal).",
                 "\(name) wartet auf eine Eingabe: Der Stopp ist vorgemerkt, wird aber erst gelesen, wenn die Sitzung weitermacht (in ihrem Terminal antworten).")
    }

    /// What to do when the list cannot be read; `deploys doctor` names what is missing.
    static func failedHint(_ error: String) -> String {
        let e = error.lowercased()
        if e.contains("jq") && (e.contains("not found") || e.contains("required") || e.contains("install")) {
            return L("jq is missing: install it (brew install jq), then press Reload.", "jq fehlt: installieren (brew install jq), dann Neu laden.")
        }
        return L("Run “deploys doctor” in a terminal; it names what is missing. Then press Reload.",
                 "„deploys doctor“ im Terminal ausführen; das nennt, was fehlt. Dann Neu laden.")
    }

    /// The question before every stuck session is asked to stop (IDEEN-26 3), naming each. Nil for fewer than two
    /// (one has its own button).
    static func stopAllQuestion(_ live: [ControlSession]) -> (title: String, info: String)? {
        let stuck = live.filter { $0.live && $0.stuck }
        guard stuck.count >= 2 else { return nil }
        // With what each one does now, so one that is in the middle of a change is seen before the click.
        let names = stuck.map { "• " + Demo.mask($0.folder) + " – " + (bash($0) ?? lastStep($0) ?? state($0)) }.joined(separator: "\n")
        return (L("Ask \(stuck.count) stuck sessions to stop?", "\(stuck.count) hängende Sitzungen stoppen lassen?"),
                L("At its next step each stops its work and reports what it has done. Nothing is ended by force.\n\(names)",
                  "Beim nächsten Schritt hört jede mit der Arbeit auf und berichtet, was sie getan hat. Nichts wird gewaltsam beendet.\n\(names)"))
    }

    /// The line after "ask all to stop": how many were asked, and each one that was not, with its error, so the
    /// right one can be tried again (review of IDEEN-26 3). The errors arrive masked; folders are masked here.
    static func stopAllSummary(asked: Int, total: Int, failed: [(folder: String, error: String)]) -> String {
        var line = L("\(asked) of \(total) sessions were asked to stop and report.", "\(asked) von \(total) Sitzungen sollen anhalten und berichten.")
        for f in failed {
            line += "\n" + L("Not asked: \(Demo.mask(f.folder)) – \(f.error)", "Nicht gefragt: \(Demo.mask(f.folder)) – \(f.error)")
        }
        return line
    }

    /// Each running call: "5 min · 3 processes · npm test" (IDEEN-18 2).
    static func callLines(_ s: ControlSession) -> [String] {
        s.calls.map { c in
            let cmd = String(shownCommand(c.command).prefix(100))
            let procs = c.procs.map { $0 > 1 ? L(" · \($0) processes", " · \($0) Prozesse") : "" } ?? ""
            return span(c.ageS) + procs + " · " + cmd
        }
    }

    static func callsTitle(_ n: Int) -> String {
        L("\(n) \(n == 1 ? "call" : "calls") running", "\(n) \(n == 1 ? "Aufruf läuft" : "Aufrufe laufen")")
    }

    /// Ready texts for the message sheet (IDEEN-18 4). Plain requests: none approves or allows anything.
    static var templates: [String] {
        [L("What is the status? Answer in three lines.", "Wie ist der Stand? Antworte in drei Zeilen."),
         L("Run the tests and report the result.", "Lass die Tests laufen und berichte das Ergebnis."),
         L("Commit and push what is finished, then report.", "Committe und pushe, was fertig ist, und berichte dann."),
         L("Stop the long-running command and say why it took so long.", "Beende den lang laufenden Befehl und sag, warum er so lange gebraucht hat.")]
    }

    /// The most a message may hold: `deploys control send` refuses more (IDEEN-24 1). Counted as the shell counts
    /// characters, by Unicode scalar, on the text as it is sent (trimmed).
    static let maxMessage = 2000
    static func messageLength(_ text: String) -> Int { text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count }
    /// "1834 / 2000" from 1500 characters on; nil below.
    static func lengthNote(_ text: String) -> String? {
        let n = messageLength(text)
        guard n >= 1500 else { return nil }
        return n > maxMessage ? L("\(n) / \(maxMessage) – too long to send", "\(n) / \(maxMessage) – zu lang zum Senden") : "\(n) / \(maxMessage)"
    }
    /// Send is on for a text that is not empty and not too long.
    static func canSend(_ text: String) -> Bool { (1...maxMessage).contains(messageLength(text)) }

    /// What the session does now, for the top of its message sheet (IDEEN-27 6): an open question first, then the
    /// running command (masked), then the last step. Nil when nothing is known.
    static func sheetContext(_ s: ControlSession) -> String? { askingHint(s) ?? bash(s) ?? lastStep(s) }

    /// A question about the running command (IDEEN-26 5): "What is `npm test` doing, and how long will it take?",
    /// the command masked and cut at 80 characters. Nil while no command runs.
    static func commandQuestion(_ s: ControlSession) -> String? {
        guard let b = s.bash, !b.command.isEmpty else { return nil }
        let c = shownCommand(b.command).replacingOccurrences(of: "`", with: "'")
        let cut = c.count > 80 ? String(c.prefix(80)) + "…" : c
        return L("What is `\(cut)` doing, and how long will it take?", "Was macht `\(cut)` gerade, und wie lange dauert es noch?")
    }

    /// "Use the last message" in the message sheet (IDEEN-23 8): the last text sent to this session, unless the field
    /// already holds it. Only fills the field; it is sent with Send.
    static func againText(last: String?, current: String) -> String? {
        guard let last, !last.isEmpty, last != current else { return nil }
        return last
    }

    /// The drafts after a message sheet closes (IDEEN-23 2): a cancelled text is kept for that session, an empty or
    /// sent one (`text` "") removes it. Only in memory, never written to disk: a draft may hold what should not be kept.
    static func keepDraft(_ text: String, for id: String, in drafts: [String: String]) -> [String: String] {
        var d = drafts
        d[id] = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        return d
    }

    /// A message `control send` refused comes back as the draft. When a newer draft was written meanwhile, both stay:
    /// the newer one first, then the refused one.
    static func restoreDraft(_ failed: String, for id: String, in drafts: [String: String]) -> [String: String] {
        guard let now = drafts[id], !now.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, now != failed else {
            return keepDraft(failed, for: id, in: drafts)
        }
        return keepDraft(now + "\n\n" + failed, for: id, in: drafts)
    }

    /// The own templates with `text` added as a new line (IDEEN-31 3); nil when it cannot be one: empty, more than
    /// one line, looks like a secret, already a template, or ten own ones already.
    static func addingTemplate(_ text: String, custom: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(where: \.isNewline), !looksSecret(t), !allTemplates(custom: custom).contains(t) else { return nil }
        guard allTemplates(custom: custom).count < templates.count + 10 else { return nil }
        let base = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? t : base + "\n" + t
    }
    /// The fixed templates, then the person's own (IDEEN-23 1): one per line of `custom`, trimmed, each once,
    /// at most ten. A line that looks like a secret is left out, so no key sits in a menu.
    static func allTemplates(custom: String) -> [String] {
        var out = templates
        for line in custom.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, !out.contains(t), !looksSecret(t), out.count < templates.count + 10 else { continue }
            out.append(t)
        }
        return out
    }

    /// The list as the window shows it: all live sessions, or only the stuck ones.
    static func shown(_ live: [ControlSession], onlyStuck: Bool) -> [ControlSession] { onlyStuck ? live.filter(\.stuck) : live }
    /// Sessions that ended or vanished in the last 10 minutes, newest first, at most five (IDEEN-19 8),
    /// so a session that drops out of the list is explained. Without a time they are left out.
    static func recentlyEnded(_ all: [ControlSession], now: Date) -> [ControlSession] {
        let t = now.timeIntervalSince1970
        return Array(all.filter { !$0.live && ($0.lastAt.map { t - $0 <= 600 && t - $0 >= -60 } ?? false) }
            .sorted { ($0.lastAt ?? 0) > ($1.lastAt ?? 0) }.prefix(5))
    }
    /// " · ran 2 h" after an ended line (IDEEN-28 7): from its start to its last event; nil without both.
    static func ranFor(_ s: ControlSession) -> String? {
        guard let start = s.startedAt, start > 0, let end = s.lastAt, end > start else { return nil }
        return L(" · ran \(span(Int(end - start)))", " · lief \(span(Int(end - start)))")
    }
    /// The heading over the "Just ended" lines (IDEEN-30 4): with the count from two on.
    static func endedTitle(_ n: Int) -> String {
        n >= 2 ? L("Just ended (\(n))", "Gerade beendet (\(n))") : L("Just ended", "Gerade beendet")
    }
    /// The last step before the session ended (IDEEN-29 6): " · last Bash", so one that stopped mid-way shows it.
    static func endedTool(_ s: ControlSession) -> String? {
        guard let t = s.lastTool, !t.isEmpty else { return nil }
        return L(" · last \(t)", " · zuletzt \(t)")
    }
    /// The whole "Just ended" line: folder and when, how long it ran, its last step.
    static func endedFull(_ s: ControlSession, now: Date) -> String {
        endedLine(s, now: now) + (ranFor(s) ?? "") + (endedTool(s) ?? "")
    }
    /// The "Just ended" lines without those hidden by the person (IDEEN-27 7); one that ends later shows again.
    static func unhiddenEnded(_ ended: [ControlSession], hidden: Set<String>) -> [ControlSession] {
        ended.filter { !hidden.contains($0.session) }
    }
    /// "shop · ended 3 min ago" or "shop · gone 3 min ago (its process no longer runs)".
    static func endedLine(_ s: ControlSession, now: Date) -> String {
        let ago = span(max(0, Int(now.timeIntervalSince1970 - (s.lastAt ?? now.timeIntervalSince1970))))
        let what = s.state == "gone" ? L("gone \(ago) ago (its process no longer runs)", "weg seit \(ago) (ihr Prozess läuft nicht mehr)")
                                     : L("ended \(ago) ago", "beendet vor \(ago)")
        return Demo.mask(s.folder) + " · " + what
    }

    /// All sessions as a short Markdown list for a ticket or a chat (IDEEN-19 7): folder as shown, state,
    /// what runs (masked) and, for stuck ones, the reason. No session IDs and no full paths.
    /// `labels`: the own names (IDEEN-31 4), put in quotes after the folder; none in demo mode, as the rows hide them.
    static func report(_ live: [ControlSession], labels: [String: String] = [:], demo: Bool = false) -> String {
        let lines = live.map { s -> String in
            var l = "- **\(Demo.mask(s.folder))**"
            if let n = label(s, labels: labels, demo: demo) { l += " \"" + n + "\"" }
            l += " · " + (s.stuck ? L("stuck", "hängt") : state(s))
            if let b = bash(s) ?? lastStep(s) { l += " · " + b }
            if s.stuck, let r = s.reason, !r.isEmpty { l += " · " + Demo.text(LogTools.maskSecrets(reasonText(r))) }
            return l
        }
        return ([L("Claude Code sessions", "Claude-Code-Sitzungen") + " (" + counts(live) + ")"] + lines).joined(separator: "\n")
    }

    /// One row as a line for a chat (IDEEN-23 7): folder, state, the running command or last step, what it waits
    /// for, and why it hangs. Secrets are masked before the command is cut; folder names masked in demo mode.
    static func rowText(_ s: ControlSession) -> String {
        var parts = [Demo.mask(s.folder), s.stuck ? L("stuck", "hängt") : state(s)]
        if let b = s.bash {
            let c = shownCommand(b.command)
            parts.append("Bash \(span(s.bashS ?? 0)): " + (c.count > 200 ? String(c.prefix(200)) + "…" : c))
        } else if let l = lastStep(s) {
            parts.append(l)
        }
        if let w = askingHint(s) ?? waitingHint(s) { parts.append(w) }
        if let c = loopHint(s) { parts.append(c) }
        if s.stuck, let r = s.reason, !r.isEmpty { parts.append(Demo.text(LogTools.maskSecrets(reasonText(r)))) }
        return parts.joined(separator: " · ")
    }

    /// The whole sent line: the note, then "picked up" and the steps since, where known.
    static func sentLine(_ text: String, at: Date, now: Date, pending: Bool, toolsAtSend: Double?, tools: Double?) -> String {
        ([sentNote(text, at: at, now: now)] + [pickedUp(pending: pending), stepsSince(atSend: toolsAtSend, now: tools)].compactMap { $0 })
            .joined(separator: " · ")
    }
    /// "picked up" after the sent line (IDEEN-28 2), once no message waits unread any more; nil while one waits.
    static func pickedUp(pending: Bool) -> String? { pending ? nil : L("picked up", "abgeholt") }

    /// "since then 12 steps" after the sent line (IDEEN-28 1); nil without counts or before a step.
    static func stepsSince(atSend: Double?, now: Double?) -> String? {
        guard let a = atSend, let n = now, n > a else { return nil }
        let d = Int(n - a)
        return d == 1 ? L("since then 1 step", "seitdem 1 Schritt") : L("since then \(d) steps", "seitdem \(d) Schritte")
    }

    /// The running Bash commands of all live sessions (IDEEN-30 6): "shop: npm test", secrets masked, folders
    /// masked in demo mode; nil when none runs one. The measured calls count first, as the hook's `bash` is
    /// cleared once a command goes to the background; `bash` is added when no call has the same command.
    static func runningText(_ live: [ControlSession]) -> String? {
        let lines = live.filter(\.live).flatMap { s -> [String] in
            var commands = s.calls.map(\.command)
            if let b = s.bash?.command, !commands.contains(b) { commands.append(b) }
            return commands.map { Demo.mask(s.folder) + ": " + shownCommand($0) }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
    /// The name a notification uses (IDEEN-30 7): the own name where one is set, else the folder; in demo mode
    /// always the masked folder, as the row hides own names there.
    static func notifyName(_ s: ControlSession, labels: [String: String], demo: Bool) -> String {
        label(s, labels: labels, demo: demo) ?? Demo.mask(s.folder)
    }
    /// The rows of all stuck sessions as text for a chat (IDEEN-28 8), one per line; empty when none is stuck.
    static func stuckText(_ live: [ControlSession]) -> String {
        live.filter { $0.live && $0.stuck }.map(rowText).joined(separator: "\n")
    }

    /// "Sent 2 min ago: What is the status?" under the row (IDEEN-19 6): one line, masked, cut at 60 characters.
    static func sentNote(_ text: String, at: Date, now: Date) -> String {
        let one = LogTools.maskSecrets(text.replacingOccurrences(of: "\n", with: " "))
        let cut = one.count > 60 ? String(one.prefix(60)) + "…" : one
        let s = max(0, Int(now.timeIntervalSince(at)))
        let when = s < 5 ? L("Sent just now", "Gerade gesendet") : L("Sent \(span(s)) ago", "Gesendet vor \(span(s))")
        return when + ": " + cut
    }

    /// True when a message looks like it holds a key or password (IDEEN-19 5): the masking would change it.
    /// A message is stored as plain text in the session's queue and read into its transcript.
    /// "Sent to 3 of 4 sessions. Failed: shop (timeout)": the count, and each failure with its reason.
    static func sendAllSummary(total: Int, failed: [(folder: String, reason: String)]) -> String {
        let ok = total - failed.count
        if failed.isEmpty {
            return total == 1 ? L("Queued for 1 session. ", "Für 1 Sitzung vorgemerkt. ") + waitingNote
                              : L("Queued for \(total) sessions; each reads it only once you type something in its terminal.",
                                  "Für \(total) Sitzungen vorgemerkt; jede liest sie erst, wenn du in ihrem Terminal etwas eingibst.")
        }
        let list = failed.map { $0.reason.isEmpty ? Demo.mask($0.folder) : "\(Demo.mask($0.folder)) (\(Demo.text(String($0.reason.prefix(80)))))" }.joined(separator: ", ")
        return L("Queued for \(ok) of \(total) sessions. Failed: \(list)", "Für \(ok) von \(total) Sitzungen vorgemerkt. Fehlgeschlagen: \(list)")
    }

    static func looksSecret(_ text: String) -> Bool { LogTools.maskSecrets(text) != text }
    static var secretWarning: String {
        L("This looks like a key or password. Messages are stored as plain text and land in the session's transcript.",
          "Das sieht nach einem Schlüssel oder Passwort aus. Nachrichten werden als Text gespeichert und landen im Verlauf der Sitzung.")
    }

    /// The stuck limits by command word (`deploys control limit --json`), by name: "xcodebuild · 45 min" (IDEEN-20 7).
    static func limitLines(_ limits: [String: Double]) -> [String] {
        limits.sorted { $0.key.lowercased() < $1.key.lowercased() }.map { "\($0.key) · \(Int($0.value)) min" }
    }

    /// The stuck reasons `deploys control list` gives (in English) in the app's language (IDEEN-20 6).
    /// An unknown text stays as it came.
    static func reasonText(_ r: String) -> String {
        func nums(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: r, range: NSRange(r.startIndex..., in: r)) else { return nil }
            return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: r).map { String(r[$0]) } }
        }
        if let n = nums(#"^a Bash call runs for (\d+) min, its limit is (\d+)"#), n.count == 2 {
            let (a, b) = (n[0], n[1])
            return L("a Bash call runs for \(a) min, its limit is \(b) (a hung test, a watcher, or an approval nobody gave)",
                     "ein Bash-Aufruf läuft seit \(a) min, seine Grenze ist \(b) (ein hängender Test, ein Watcher oder eine Freigabe, die niemand gab)")
        }
        if let n = nums(#"^no answer to a permission question for (\d+) min.*limit is (\d+)"#), n.count == 2 {
            let (a, b) = (n[0], n[1])
            return L("no answer to a permission question for \(a) min, or the approved call hangs (its limit is \(b))",
                     "seit \(a) min keine Antwort auf eine Berechtigungsfrage, oder der freigegebene Aufruf hängt (seine Grenze ist \(b))")
        }
        if let n = nums(#"^no step for (\d+) min$"#), n.count == 1 {
            let a = n[0]
            return L("no step for \(a) min", "seit \(a) min kein Schritt")
        }
        return r
    }

    /// The tooltip on the usage (IDEEN-30 5): over 100 % CPU means more than one core, and how many that is.
    static func usageHelp(_ s: ControlSession) -> String {
        let base = L("The session and everything that runs under it", "Die Sitzung und alles, was unter ihr läuft")
        guard let c = s.cpu, c > 100 else { return base }
        let cores = Int((c / 100).rounded(.up))
        return base + L(" – over 100 % CPU means more than one core: about \(cores) now",
                        " – über 100 % CPU heißt mehr als ein Kern: gerade etwa \(cores)")
    }
    /// "CPU 140 % · 2.1 GB" for the session and what runs under it (IDEEN-20 5); nil when neither is known.
    static func usage(_ s: ControlSession) -> String? {
        var parts: [String] = []
        if let c = s.cpu { parts.append("CPU \(Int(c.rounded())) %") }
        if let m = s.mb { parts.append(PerfText.gb(Int(m.rounded()))) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    /// How the totals line starts (IDEEN-32 9): how many sessions it adds up, "4 sessions: ".
    static func totalsPrefix(_ n: Int) -> String { L("\(n) sessions: ", "\(n) Sitzungen: ") }
    /// "All sessions: CPU 320 % · 6.2 GB" under the list (IDEEN-22 7), from two sessions with figures on.
    static func totals(_ live: [ControlSession]) -> String? {
        let withCPU = live.compactMap(\.cpu), withMB = live.compactMap(\.mb)
        guard max(withCPU.count, withMB.count) >= 2 else { return nil }
        var parts: [String] = []
        if !withCPU.isEmpty { parts.append("CPU \(Int(withCPU.reduce(0, +).rounded())) %") }
        if !withMB.isEmpty { parts.append(PerfText.gb(Int(withMB.reduce(0, +).rounded()))) }
        // The steps of all sessions together (IDEEN-29 5), where sessions report them.
        let steps = live.compactMap(\.tools)
        if !steps.isEmpty {
            let n = Int(steps.reduce(0, +).rounded())
            parts.append(n == 1 ? L("1 step", "1 Schritt") : L("\(n) steps", "\(n) Schritte"))
        }
        return totalsPrefix(live.count) + parts.joined(separator: " · ")
    }
    /// What the test notification (IDEEN-25 7) reports: handed to macOS, or held back here (and why it might be).
    static func testResult(_ handed: Bool) -> String {
        handed ? L("Test notification sent. If none appears, allow Deploy Center in System Settings › Notifications.",
                   "Test-Mitteilung gesendet. Erscheint keine, erlaube Deploy Center in Systemeinstellungen › Mitteilungen.")
               : L("No test notification: quiet hours, a Focus filter or the app's notification setting hold it back.",
                   "Keine Test-Mitteilung: Ruhezeiten, ein Fokus-Filter oder die Mitteilungs-Einstellung der App halten sie zurück.")
    }

    /// "2 muted" under the list (IDEEN-26 4), counting only live sessions; nil for none.
    static func mutedNote(_ muted: Set<String>, live: [ControlSession]) -> String? {
        let n = live.filter { muted.contains($0.session) }.count
        guard n > 0 else { return nil }
        return n == 1 ? L("1 session muted", "1 Sitzung stumm geschaltet") : L("\(n) sessions muted", "\(n) Sitzungen stumm geschaltet")
    }

    /// The question before all own names go (IDEEN-25 6).
    static func clearLabelsQuestion(_ n: Int) -> String {
        n == 1 ? L("Remove the one own name?", "Den einen eigenen Namen entfernen?")
               : L("Remove all \(n) own names?", "Alle \(n) eigenen Namen entfernen?")
    }

    /// Running sessions not muted yet (IDEEN-31 6): "Mute all …" shows from two on.
    static func unmutedCount(_ live: [ControlSession], muted: Set<String>) -> Int {
        live.filter { $0.live && !muted.contains($0.session) }.count
    }
    /// The question before all running sessions are muted (IDEEN-31 6).
    static func muteAllQuestion(_ n: Int) -> String {
        n == 1 ? L("Mute the one running session?", "Die eine laufende Sitzung stumm schalten?")
               : L("Mute all \(n) running sessions?", "Alle \(n) laufenden Sitzungen stumm schalten?")
    }
    /// Pinned sessions that still run (IDEEN-29 8): the button to unpin all shows from two on.
    static func pinnedCount(_ live: [ControlSession], pinned: Set<String>) -> Int {
        live.filter { pinned.contains($0.session) }.count
    }
    /// The question before all pins go (IDEEN-29 8).
    static func unpinAllQuestion(_ n: Int) -> String {
        n == 1 ? L("Unpin the one pinned session?", "Die eine angeheftete Sitzung lösen?")
               : L("Unpin all \(n) pinned sessions?", "Alle \(n) angehefteten Sitzungen lösen?")
    }

    /// All sessions together hold over 8 GB (IDEEN-25 5): the totals line turns orange and says so.
    static func memoryHeavy(_ live: [ControlSession]) -> Bool { live.compactMap(\.mb).reduce(0, +) > 8192 }
    static var memoryWarning: String { L("together over 8 GB – a session you no longer need frees memory", "zusammen über 8 GB – eine Sitzung, die du nicht mehr brauchst, gibt Speicher frei") }
    /// An outlier worth a look: two cores or more busy, or 4 GB or more.
    static func heavy(_ s: ControlSession) -> Bool { (s.cpu ?? 0) >= 200 || (s.mb ?? 0) >= 4096 }

    /// How far the running Bash call is towards its stuck limit (IDEEN-20 4): 0 below three quarters,
    /// 1 from three quarters, 2 at or past it; nil without a call or a limit.
    static func limitLevel(_ s: ControlSession) -> Int? {
        guard s.bash != nil, let run = s.bashS, let lim = s.stuckAfterMin, lim > 0 else { return nil }
        let f = Double(run) / (lim * 60)
        return f >= 1 ? 2 : f >= 0.75 ? 1 : 0
    }
    /// How far the running call is towards its stuck limit, 0 to 1, for a thin bar under it (IDEEN-28 5).
    static func limitFraction(_ s: ControlSession) -> Double? {
        guard s.bash != nil, let run = s.bashS, let lim = s.stuckAfterMin, lim > 0 else { return nil }
        return min(1, max(0, Double(run) / (lim * 60)))
    }
    /// " · limit 20 min" after the Bash line.
    static func limitText(_ s: ControlSession) -> String? {
        guard limitLevel(s) != nil, let lim = s.stuckAfterMin else { return nil }
        return L(" · limit \(Int(lim)) min", " · Grenze \(Int(lim)) min")
    }

    /// One line per handover, newest first: "10:02 · UserPromptSubmit · What is the status?" (masked, one line, cut).
    static func deliveredLines(_ log: ControlLog) -> [String] {
        log.delivered.reversed().map { e in
            let when = e.at.map { uiTime(Date(timeIntervalSince1970: $0)) } ?? "?"
            let one = LogTools.maskSecrets(e.text.replacingOccurrences(of: "\n", with: " "))
            return when + " · " + e.event + " · " + (one.count > 120 ? String(one.prefix(120)) + "…" : one)
        }
    }

    /// Notifications of the sessions paused until a time (IDEEN-24 6); 0 or a past time means not paused. The
    /// bookkeeping goes on meanwhile, so nothing from the pause is announced afterwards.
    static let pauseKey = "sessionControlPausedUntil"
    static func isPaused(until: Double, now: Date) -> Bool { until > now.timeIntervalSince1970 }
    static func pauseText(until: Double, now: Date) -> String? {
        guard isPaused(until: until, now: now) else { return nil }
        let t = uiTime(Date(timeIntervalSince1970: until))
        return L("Notifications paused until \(t)", "Mitteilungen pausiert bis \(t)")
    }

    /// The "Handed over" lines for the clipboard (IDEEN-24 5): a heading with the folder, then the lines as shown
    /// (already masked). Empty when there is nothing to copy.
    static func handedCopy(folder: String, lines: [String]) -> String {
        guard !lines.isEmpty else { return "" }
        return ([L("Handed over to \(Demo.mask(folder)):", "An \(Demo.mask(folder)) übergeben:")] + lines).joined(separator: "\n")
    }

    /// A short badge for where the session runs (IDEEN-22 4): "CLI", "VS Code", "Desktop", "SDK"; nil when unknown.
    static func origin(_ s: ControlSession) -> String? {
        guard let e = s.entrypoint?.lowercased(), !e.isEmpty else { return nil }
        if e.contains("vscode") { return "VS Code" }
        if e.contains("desktop") { return "Desktop" }
        if e.contains("jetbrains") { return "JetBrains" }
        if e.hasPrefix("sdk") { return "SDK" }
        if e == "cli" { return "CLI" }
        return String(e.prefix(12))
    }

    /// The origins among the live sessions (IDEEN-25 4), sorted; the filter shows from two on.
    static func origins(_ live: [ControlSession]) -> [String] { Array(Set(live.compactMap(origin))).sorted() }
    /// Only the sessions of one origin; "" or an origin none of them has (any more) keeps the whole list.
    static func byOrigin(_ list: [ControlSession], _ o: String) -> [ControlSession] {
        let hit = list.filter { origin($0) == o }
        return o.isEmpty || hit.isEmpty ? list : hit
    }

    /// The person's own name for a session (IDEEN-22 3): only on this Mac, cut at 40 characters, never in demo mode.
    static func label(_ s: ControlSession, labels: [String: String], demo: Bool) -> String? {
        guard !demo, let l = labels[s.session]?.trimmingCharacters(in: .whitespacesAndNewlines), !l.isEmpty else { return nil }
        return l.count > 40 ? String(l.prefix(40)) + "…" : l
    }

    /// Pinned sessions come right after the stuck ones (IDEEN-22 2); the order inside each part stays.
    static func pinnedFirst(_ list: [ControlSession], pinned: Set<String>) -> [ControlSession] {
        let stuck = list.filter(\.stuck), rest = list.filter { !$0.stuck }
        return stuck + rest.filter { pinned.contains($0.session) } + rest.filter { !pinned.contains($0.session) }
    }

    /// "Waiting first" (IDEEN-25 8): the sessions that wait for a message come right after the stuck ones; the order
    /// inside each part stays (pinned ones first, as `pinnedFirst` put them).
    static func waitingFirst(_ list: [ControlSession], _ on: Bool) -> [ControlSession] {
        guard on else { return list }
        let waits = { (s: ControlSession) in !s.stuck && s.state == "waiting" }
        return list.filter(\.stuck) + list.filter(waits) + list.filter { !$0.stuck && !waits($0) }
    }

    /// Muted sessions (IDEEN-22 1): what is announced leaves them out, and only live ones stay muted.
    static func unmuted(_ announce: [ControlSession], muted: Set<String>) -> [ControlSession] { announce.filter { !muted.contains($0.session) } }
    static func pruneMuted(_ muted: Set<String>, live: [ControlSession]) -> Set<String> { muted.intersection(live.map(\.session)) }

    /// The last `n` handovers for the message sheet, newest first (IDEEN-21 8), so one knows what it already got.
    static func recentHanded(_ log: ControlLog, n: Int = 3) -> [String] { Array(deliveredLines(log).prefix(n)) }

    /// "message waiting 3 min" (IDEEN-20 2), from the age of the oldest unread message; nil when none waits.
    static func pendingText(_ s: ControlSession) -> String? {
        guard s.pending else { return nil }
        let later = s.state == "waiting" ? L(", read once you type there", ", wird gelesen, wenn du dort tippst") : ""
        guard let p = s.pendingS, p >= 5 else { return L("message waiting", "Nachricht wartet") + later }
        return L("message waiting \(span(Int(p)))", "Nachricht wartet seit \(span(Int(p)))") + later
    }

    /// A message unread for 10 minutes (IDEEN-31 2): the session takes no step, so it may be stuck or idle.
    static func pendingStale(_ s: ControlSession) -> Bool { s.live && s.pending && (s.pendingS ?? 0) >= 600 }
    static func pendingHelp(_ s: ControlSession) -> String {
        if s.state == "waiting" { return waitingNote }
        return pendingStale(s) ? L("Unread for over 10 minutes: the session takes no step. It reads the message at its next one.",
                            "Seit über 10 Minuten ungelesen: die Sitzung macht keinen Schritt. Sie liest die Nachricht beim nächsten.")
                        : L("The session reads the message at its next step.", "Die Sitzung liest die Nachricht beim nächsten Schritt.")
    }

    /// "Waits 3 min for your answer in its terminal" (IDEEN-20 1): a permission question is open. Only shown;
    /// the answer is given in the session's own terminal, never here.
    /// "In circles: the same error 3×" (a loop of `control list`): only shown and told, nothing is stopped. Nil without one.
    static func loopHint(_ s: ControlSession) -> String? {
        guard s.live, let l = s.loop else { return nil }
        return l.kind == "error" ? L("In circles: the same error \(l.count)×", "Dreht sich im Kreis: derselbe Fehler \(l.count)×")
                                 : L("In circles: the same call \(l.count)×", "Dreht sich im Kreis: derselbe Aufruf \(l.count)×")
    }

    /// One notification per session and loop: the same error later is news again only after it stopped.
    static func loopKey(_ s: ControlSession) -> String? {
        guard let l = s.loop else { return nil }
        return "\(s.session):\(l.kind):" + l.what.replacingOccurrences(of: "[0-9]+", with: "#", options: .regularExpression)
    }

    static func askingHint(_ s: ControlSession) -> String? {
        guard s.live, s.asking?.kind == "permission" else { return nil }
        let t = span(max(0, Int(s.askingS ?? 0)))
        return L("Waits \(t) for your answer in its terminal", "Wartet seit \(t) auf deine Antwort im Terminal")
    }

    /// "Waiting for you for 12 min" (IDEEN-19 4): a waiting session idle for 10 minutes or more. Only a hint;
    /// nothing is answered for the person. Nil for stuck sessions (their reason says more).
    static func waitingHint(_ s: ControlSession) -> String? {
        guard s.state == "waiting", !s.stuck, let idle = s.idleS, idle >= 600 else { return nil }
        return L("Waiting for you for \(span(idle))", "Wartet seit \(span(idle)) auf dich")
    }

    /// Quiet (IDEEN-23 5): nothing done for over two hours, and nothing waits on the person: not stuck, not waiting
    /// for a message, no question open.
    static func isQuiet(_ s: ControlSession) -> Bool {
        s.live && !s.stuck && s.state != "waiting" && s.asking == nil && (s.idleS ?? 0) >= 7200
    }
    /// The rows left when quiet ones are hidden (pinned ones always stay), and how many were hidden.
    static func hidingQuiet(_ list: [ControlSession], _ on: Bool, pinned: Set<String>) -> (shown: [ControlSession], hidden: Int) {
        guard on else { return (list, 0) }
        let shown = list.filter { !isQuiet($0) || pinned.contains($0.session) }
        return (shown, list.count - shown.count)
    }
    static func quietHidden(_ n: Int) -> String {
        n == 1 ? L("1 quiet session hidden (nothing done for over 2 h)", "1 ruhige Sitzung ausgeblendet (seit über 2 h nichts getan)")
               : L("\(n) quiet sessions hidden (nothing done for over 2 h)", "\(n) ruhige Sitzungen ausgeblendet (seit über 2 h nichts getan)")
    }

    /// "Most load first" (IDEEN-23 4): the stuck ones stay on top, then by CPU (none last), then by memory, then by folder.
    static func byLoad(_ live: [ControlSession]) -> [ControlSession] {
        live.sorted {
            let a = ($0.stuck ? 0 : 1, -($0.cpu ?? -1), -($0.mb ?? -1)), b = ($1.stuck ? 0 : 1, -($1.cpu ?? -1), -($1.mb ?? -1))
            return a != b ? a < b : ($0.folder.lowercased(), $0.session) < ($1.folder.lowercased(), $1.session)
        }
    }
    /// "Newest first" (IDEEN-24 2): the stuck ones stay on top, then by start time, latest first (none last), then by folder.
    static func byStart(_ live: [ControlSession]) -> [ControlSession] {
        live.sorted {
            let a = ($0.stuck ? 0 : 1, -($0.startedAt ?? -1)), b = ($1.stuck ? 0 : 1, -($1.startedAt ?? -1))
            return a != b ? a < b : ($0.folder.lowercased(), $0.session) < ($1.folder.lowercased(), $1.session)
        }
    }
    /// "By name" (IDEEN-27 2): the stuck ones stay on top, then by the own name, else the folder, case ignored.
    static func byName(_ live: [ControlSession], labels: [String: String], demo: Bool) -> [ControlSession] {
        let name = { (s: ControlSession) in (label(s, labels: labels, demo: demo) ?? s.folder).lowercased() }
        return live.sorted {
            let a = ($0.stuck ? 0 : 1, name($0), $0.session), b = ($1.stuck ? 0 : 1, name($1), $1.session)
            return a < b
        }
    }
    /// The orders as the picker lists them (IDEEN-32 8), and the one `by` steps from `current`, wrapping round;
    /// an unknown one starts at the first.
    static let sortOrders = ["folder", "idle", "load", "new", "name", "steps", "old", "memory"]
    static func nextSort(_ current: String, by step: Int) -> String {
        guard let i = sortOrders.firstIndex(of: current) else { return sortOrders[0] }
        let n = sortOrders.count
        return sortOrders[((i + step) % n + n) % n]
    }
    /// "Most memory first" (IDEEN-32 4): the stuck ones stay on top, then by `mb` (none last), then by folder.
    static func byMemory(_ live: [ControlSession]) -> [ControlSession] {
        live.sorted {
            let a = ($0.stuck ? 0 : 1, -($0.mb ?? -1)), b = ($1.stuck ? 0 : 1, -($1.mb ?? -1))
            return a != b ? a < b : ($0.folder.lowercased(), $0.session) < ($1.folder.lowercased(), $1.session)
        }
    }
    /// "Longest running first" (IDEEN-30 3), the opposite of "Newest first": the stuck ones stay on top, then by
    /// `startedAt` ascending (none last), then by folder.
    static func byAge(_ live: [ControlSession]) -> [ControlSession] {
        live.sorted {
            let a = ($0.stuck ? 0 : 1, $0.startedAt == nil ? 1 : 0, $0.startedAt ?? 0)
            let b = ($1.stuck ? 0 : 1, $1.startedAt == nil ? 1 : 0, $1.startedAt ?? 0)
            return a != b ? a < b : ($0.folder.lowercased(), $0.session) < ($1.folder.lowercased(), $1.session)
        }
    }
    /// "Most steps first" (IDEEN-29 3): the stuck ones stay on top, then by `tools` (none last), then by folder.
    static func bySteps(_ live: [ControlSession]) -> [ControlSession] {
        live.sorted {
            let a = ($0.stuck ? 0 : 1, -($0.tools ?? -1)), b = ($1.stuck ? 0 : 1, -($1.tools ?? -1))
            return a != b ? a < b : ($0.folder.lowercased(), $0.session) < ($1.folder.lowercased(), $1.session)
        }
    }
    /// The list in the order the picker names: "idle", "load", "new", "name" (with `labels`), "steps", "old", "memory", or the usual one.
    static func ordered(_ live: [ControlSession], by order: String, labels: [String: String] = [:], demo: Bool = false) -> [ControlSession] {
        switch order {
        case "name": return byName(live, labels: labels, demo: demo)
        case "idle": return byIdle(live)
        case "load": return byLoad(live)
        case "new": return byStart(live)
        case "steps": return bySteps(live)
        case "old": return byAge(live)
        case "memory": return byMemory(live)
        default: return live
        }
    }

    /// "Longest idle first" (IDEEN-19 3): the stuck ones stay on top, then by `idleS` (none last), then by folder.
    static func byIdle(_ live: [ControlSession]) -> [ControlSession] {
        live.sorted {
            let a = ($0.stuck ? 0 : 1, -($0.idleS ?? -1)), b = ($1.stuck ? 0 : 1, -($1.idleS ?? -1))
            return a != b ? a < b : ($0.folder.lowercased(), $0.session) < ($1.folder.lowercased(), $1.session)
        }
    }

    /// The search over the sessions (IDEEN-19 2): every word must appear in the folder as shown, the state,
    /// the last tool or the running command (masked); case is ignored. An empty search keeps all.
    /// `label` is the session's own name (IDEEN-25 1), found too; nil in demo mode, as the row hides it there.
    /// `pinned` and `muted` say whether this session is pinned or muted here, for `is:pinned` and `is:muted`.
    static func matches(_ s: ControlSession, _ query: String, label: String? = nil, pinned: Bool = false, muted: Bool = false) -> Bool {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let hay = [Demo.mask(s.folder), s.state, state(s), s.lastTool ?? "", s.reason ?? "", s.reason.map(reasonText) ?? "",
                   s.bash.map { LogTools.maskSecrets($0.command) } ?? "", label ?? ""]
            + s.calls.map { LogTools.maskSecrets($0.command) }
        let text = hay.joined(separator: "\n").lowercased()
        return words.allSatisfy { w in
            if let t = isToken(String(w)) { return t(s) }
            if let f = ownToken(String(w), label: label, pinned: pinned, muted: muted) { return f }
            return text.contains(w)
        }
    }
    /// Search words that test what is kept on this Mac, not the session (IDEEN-30 1): `is:named` has an own name
    /// (none in demo mode, as the row hides them); `is:pinned` and `is:muted` since IDEEN-30 8. nil for any other word.
    static func ownToken(_ w: String, label: String?, pinned: Bool = false, muted: Bool = false) -> Bool? {
        switch w {
        case "is:named": return label != nil
        case "is:pinned": return pinned
        case "is:muted": return muted
        default: return nil
        }
    }
    /// The search history with `query` on top (IDEEN-32 3): trimmed, each once, at most five; an empty search or one
    /// that looks like a secret is not kept.
    static func rememberSearch(_ query: String, history: String) -> String {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !looksSecret(q) else { return history }
        return ([q] + searchList(history).filter { $0 != q }).prefix(5).joined(separator: "\n")
    }
    static func searchList(_ history: String) -> [String] {
        history.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    /// The last sent message to copy (IDEEN-32 7): whole, trimmed, secrets masked; nil when empty.
    static func sentCopy(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : LogTools.maskSecrets(t)
    }
    /// "3 of 8" next to the search (IDEEN-29 7): how many live sessions the search finds; nil without a search.
    static func searchCount(_ live: [ControlSession], _ query: String, labels: [String: String], demo: Bool,
                            pinned: Set<String> = [], muted: Set<String> = []) -> String? {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let n = live.filter {
            matches($0, query, label: label($0, labels: labels, demo: demo), pinned: pinned.contains($0.session), muted: muted.contains($0.session))
        }.count
        return L("\(n) of \(live.count)", "\(n) von \(live.count)")
    }
    /// The number after `prefix` in a search word ("steps>50" → 50); nil when the word does not start so or no
    /// number follows.
    static func numberToken(_ w: String, _ prefix: String) -> Double? {
        guard w.hasPrefix(prefix) else { return nil }
        return Double(w.dropFirst(prefix.count))
    }
    /// `is:stuck`, `is:waiting`, `is:working` in the search (IDEEN-28 6): a test of the state, not of the text;
    /// `is:asking` (a permission question open) and `is:quiet` (over two hours still) since IDEEN-29 1; `is:heavy`
    /// (the orange usage) and `is:unread` (a message still waits) since IDEEN-31 1; `is:long` (the hint to start
    /// afresh shows) since IDEEN-31 8; `is:bash` (a Bash call runs now) since IDEEN-32 2.
    static func isToken(_ w: String) -> ((ControlSession) -> Bool)? {
        switch w {
        case "is:stuck": return { $0.stuck }
        case "is:waiting": return { !$0.stuck && $0.state == "waiting" }
        case "is:working": return { !$0.stuck && $0.state == "working" }
        case "is:asking": return { $0.live && $0.asking?.kind == "permission" }
        case "is:quiet": return { isQuiet($0) }
        case "is:heavy": return { heavy($0) }
        case "is:unread": return { $0.live && $0.pending }
        case "is:long": return { longHint($0, now: Date()) != nil }
        case "is:bash": return { $0.live && $0.bash != nil }
        default:
            // `tool:bash` (IDEEN-29 2): the last step was this tool; case is ignored, an empty name matches nothing.
            // `steps>50` and `cpu>100` (IDEEN-32 1): more than the number; a word that is no number is plain text.
            if let n = numberToken(w, "steps>") { return { ($0.tools ?? 0) > n } }
            if let n = numberToken(w, "cpu>") { return { ($0.cpu ?? 0) > n } }
            if let n = numberToken(w, "failed>") { return { ($0.failures ?? 0) > n } }
            // `dir:shop` (IDEEN-30 2): only the folder as shown (masked in demo mode), a part is enough.
            if w.hasPrefix("dir:") {
                let part = String(w.dropFirst(4))
                return { !part.isEmpty && Demo.mask($0.folder).lowercased().contains(part) }
            }
            guard w.hasPrefix("tool:") else { return nil }
            let name = String(w.dropFirst(5))
            return { !name.isEmpty && ($0.lastTool ?? "").lowercased() == name }
        }
    }
    /// The one-click question (IDEEN-22 6): the first template. Not while a message still waits unread, so a
    /// second click does not pile up the same question.
    static var statusQuestion: String { templates[0] }
    static func canAskStatus(_ s: ControlSession, sending: Set<String> = []) -> Bool { s.live && !s.pending && !sending.contains(s.session) }

    /// "Only waiting (n)" (IDEEN-22 5): the live sessions in the state waiting, the ones a message to all reaches.
    static func onlyWaiting(_ list: [ControlSession], _ on: Bool) -> [ControlSession] { on ? list.filter { $0.state == "waiting" && !$0.stuck } : list }
    static func onlyWaitingTitle(_ n: Int) -> String { L("Only waiting (\(n))", "Nur wartende (\(n))") }
    /// Only the pinned sessions (IDEEN-27 5); with none pinned among them the list stays whole.
    static func onlyPinned(_ list: [ControlSession], _ on: Bool, pinned: Set<String>) -> [ControlSession] {
        let hit = list.filter { pinned.contains($0.session) }
        return on && !hit.isEmpty ? hit : list
    }
    static func onlyPinnedTitle(_ n: Int) -> String { L("Only pinned (\(n))", "Nur angeheftete (\(n))") }
    static func onlyStuckTitle(_ n: Int) -> String { L("Only stuck (\(n))", "Nur hängende (\(n))") }

    /// "Could not read the sessions: … · as of 3 min ago (10:02)"
    static func failedNote(_ error: String, loadedAt: Date?, now: Date) -> String {
        let head = L("Could not read the sessions: ", "Sitzungen nicht lesbar: ") + error
        guard let at = loadedAt else { return head }
        return head + " · " + StaleList.asOf(at, now: now)
    }

    /// The session's folder for the Finder: an absolute path that exists, nil otherwise (IDEEN-18 7).
    static func folderURL(_ s: ControlSession, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL? {
        guard s.cwd.hasPrefix("/"), exists(s.cwd) else { return nil }
        return URL(fileURLWithPath: s.cwd, isDirectory: true)
    }

    /// The folder paths of all running sessions (IDEEN-31 7), one per line, each once, in list order; nil in demo
    /// mode or when there is none.
    static func folderPaths(_ live: [ControlSession], demo: Bool) -> String? {
        var seen = Set<String>(), out: [String] = []
        for s in live where s.live {
            if let p = copyablePath(s, demo: demo), seen.insert(p).inserted { out.append(p) }
        }
        return out.isEmpty ? nil : out.joined(separator: "\n")
    }
    /// The folder path to copy (IDEEN-24 8): the absolute path, not in demo mode (it would show the real one).
    static func copyablePath(_ s: ControlSession, demo: Bool) -> String? {
        guard !demo, s.cwd.hasPrefix("/") else { return nil }
        return s.cwd
    }

    /// The app that "Open in Terminal" uses (IDEEN-28 4): macOS's own Terminal, given the folder to open in.
    static let terminalApp = "com.apple.Terminal"

    /// The tooltip on a folder name that may be cut in the middle (IDEEN-27 8): the whole path, or only the
    /// (masked) folder name in demo mode.
    static func folderHelp(_ s: ControlSession, demo: Bool) -> String { demo ? Demo.mask(s.folder) : s.cwd }

    /// The transcript path to copy (IDEEN-27 4): an absolute path, not in demo mode (it holds the real folder names).
    static func copyableTranscript(_ s: ControlSession, demo: Bool) -> String? {
        guard !demo, let t = s.transcript, t.hasPrefix("/") else { return nil }
        return t
    }

    /// The transcript file for the Finder (IDEEN-22 8): an absolute path that exists, nil otherwise.
    static func transcriptURL(_ s: ControlSession, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL? {
        guard let t = s.transcript, t.hasPrefix("/"), exists(t) else { return nil }
        return URL(fileURLWithPath: t)
    }

    /// "updated 20 s ago" (IDEEN-18 8).
    static func updatedText(_ at: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(at)))
        return s < 5 ? L("updated just now", "gerade aktualisiert") : L("updated \(span(s)) ago", "aktualisiert vor \(span(s))")
    }

    /// "3 working · 1 waiting · 1 stuck" for the title (IDEEN-19 1); a stuck session counts only as stuck.
    /// "2 messages not read yet" at the top (IDEEN-26 6): live sessions that have not picked up a message; nil for none.
    static func unreadNote(_ live: [ControlSession]) -> String? {
        let n = live.filter { $0.live && $0.pending }.count
        guard n > 0 else { return nil }
        return n == 1 ? L("1 session has not read its message yet", "1 Sitzung hat ihre Nachricht noch nicht gelesen")
                      : L("\(n) sessions have not read their message yet", "\(n) Sitzungen haben ihre Nachricht noch nicht gelesen")
    }

    static func counts(_ live: [ControlSession]) -> String {
        let stuck = live.filter(\.stuck).count
        let working = live.filter { !$0.stuck && $0.state == "working" }.count
        let waiting = live.filter { !$0.stuck && $0.state == "waiting" }.count
        var parts: [String] = []
        if working > 0 { parts.append((working == 1 ? L("\(working) working", "\(working) arbeitet") : L("\(working) working", "\(working) arbeiten"))) }
        if waiting > 0 { parts.append((waiting == 1 ? L("\(waiting) waiting", "\(waiting) wartet") : L("\(waiting) waiting", "\(waiting) warten"))) }
        if stuck > 0 { parts.append((stuck == 1 ? L("\(stuck) stuck", "\(stuck) hängt") : L("\(stuck) stuck", "\(stuck) hängen"))) }
        return parts.joined(separator: " · ")
    }

    static func summary(_ all: [ControlSession]) -> String {
        let l = live(all), stuck = l.filter(\.stuck).count
        // Exactly one hangs: name it, so the menu says where to look (IDEEN-20 8).
        if stuck == 1, let one = l.first(where: \.stuck) {
            let f = Demo.mask(one.folder)
            return L("Claude Code: \(l.count) live, \(f) hangs", "Claude Code: \(l.count) aktiv, \(f) hängt")
        }
        if stuck > 0 { return L("Claude Code: \(l.count) live, \(stuck) stuck", "Claude Code: \(l.count) aktiv, \(stuck) hängen") }
        return L("Claude Code: \(l.count) live", "Claude Code: \(l.count) aktiv")
    }

    /// The menu bar lines under the summary (IDEEN-24 4): up to three sessions that need the person, the stuck ones
    /// first, then the waiting ones, longest idle first. "shop – hangs", "docs – waits 12 min".
    static func menuLines(_ all: [ControlSession]) -> [String] { menuItems(all).map(\.text) }
    /// The same lines with the session as their identity: two sessions in one folder read alike.
    struct MenuItem: Equatable { let id: String; let text: String }
    static func menuItems(_ all: [ControlSession]) -> [MenuItem] {
        let l = live(all)
        let stuck = l.filter(\.stuck).map { MenuItem(id: $0.session, text: Demo.mask($0.folder) + " – " + L("hangs", "hängt")) }
        let circles = l.filter { !$0.stuck && $0.loop != nil }
            .map { MenuItem(id: $0.session, text: Demo.mask($0.folder) + " – " + L("in circles", "im Kreis")) }
        let waiting = l.filter { !$0.stuck && $0.loop == nil && $0.state == "waiting" }.sorted { ($0.idleS ?? 0) > ($1.idleS ?? 0) }
            .map { MenuItem(id: $0.session, text: Demo.mask($0.folder) + " – " + L("waits \(span(max(0, $0.idleS ?? 0)))", "wartet seit \(span(max(0, $0.idleS ?? 0)))")) }
        return Array((stuck + circles + waiting).prefix(3))
    }

    /// One notification per session and reason: a different reason later is news again. The numbers are left
    /// out: the reason says "runs for 25 min", and the next minute must not announce the same hang again.
    static func stuckKey(_ s: ControlSession) -> String {
        "\(s.session):" + (s.reason ?? "").replacingOccurrences(of: "[0-9]+", with: "#", options: .regularExpression)
    }

    /// The running Bash command for the clipboard (IDEEN-21 7): whole, but with secrets masked; nil without a call.
    static func copyableCommand(_ s: ControlSession) -> String? {
        guard let c = s.bash?.command, !c.isEmpty else { return nil }
        return LogTools.maskSecrets(c)
    }

    /// The command to continue the session in a terminal on this Mac (IDEEN-23 6): `cd '<folder>' && claude --resume <id>`,
    /// the folder in single quotes (a quote inside is closed, escaped and reopened). Nil for an ID that is not plain
    /// letters, digits and dashes, or an empty folder, so nothing odd ends up in a shell, and in demo mode. Only copied, never run.
    static func resumeCommand(_ s: ControlSession, demo: Bool = Demo.on) -> String? {
        // Demo mode copies no real folder, as the other copy actions.
        guard !demo else { return nil }
        let ok = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        guard !s.session.isEmpty, s.session.unicodeScalars.allSatisfy(ok.contains), !s.cwd.isEmpty else { return nil }
        return "cd '" + s.cwd.replacingOccurrences(of: "'", with: #"'\''"#) + "' && claude --resume " + s.session
    }

    /// The commands that resume all shown "Just ended" sessions (IDEEN-29 4), one per line; nil when none has one.
    static func resumeAll(_ ended: [ControlSession]) -> String? {
        let lines = ended.compactMap { resumeCommand($0) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Seconds between two reads (IDEEN-21 6): every 5 while the window is open, every 20 otherwise.
    static func interval(windowOpen: Bool) -> UInt64 { windowOpen ? 5 : 20 }

    /// The window title (IDEEN-21 5): "Claude Code sessions – 1 stuck", or how many wait for an answer; plain otherwise.
    /// `paused`: notifications are paused (IDEEN-32 10); said when nothing hangs and nothing asks.
    static func windowTitle(_ live: [ControlSession], paused: Bool = false) -> String {
        let base = L("Claude Code sessions", "Claude-Code-Sitzungen")
        let stuck = live.filter(\.stuck).count
        if stuck > 0 { return base + " – " + (stuck == 1 ? L("1 stuck", "1 hängt") : L("\(stuck) stuck", "\(stuck) hängen")) }
        let asking = live.filter { $0.asking?.kind == "permission" }.count
        if asking > 0 { return base + " – " + (asking == 1 ? L("1 waits for your answer", "1 wartet auf deine Antwort")
                                                            : L("\(asking) wait for your answer", "\(asking) warten auf deine Antwort")) }
        if paused { return base + " – " + L("notifications paused", "Mitteilungen pausiert") }
        return base
    }

    /// The sessions a message to "all waiting" goes to (IDEEN-21 4): live and in the state waiting.
    /// "Next waiting" (⌘J, IDEEN-24 3): the waiting session idle longest, ties by folder. Nil when none waits.
    static func longestWaiting(_ live: [ControlSession]) -> ControlSession? {
        waitingTargets(live).min {
            let a = (-($0.idleS ?? 0), $0.folder.lowercased(), $0.session), b = (-($1.idleS ?? 0), $1.folder.lowercased(), $1.session)
            return a < b
        }
    }
    static func waitingTargets(_ live: [ControlSession]) -> [ControlSession] { live.filter { $0.live && $0.state == "waiting" } }
    /// Under the field of the "all waiting" sheet (IDEEN-26 7): who gets it, before Send. "To: shop, docs, api".
    static func targetsLine(_ targets: [ControlSession]) -> String {
        let names = targets.map { Demo.mask($0.folder) }
        let shown = names.count > 6 ? names.prefix(6).joined(separator: ", ") + " …" : names.joined(separator: ", ")
        return L("To: \(shown)", "An: \(shown)")
    }
    /// The question before it is sent, naming every folder.
    static func allQuestion(_ targets: [ControlSession]) -> (title: String, info: String) {
        let names = targets.map { "• " + Demo.mask($0.folder) }.joined(separator: "\n")
        return (L("Queue this message for \(targets.count) waiting sessions?", "Diese Nachricht für \(targets.count) wartende Sitzungen vormerken?"),
                L("A waiting session takes no step. Each reads it only once you type something in its terminal:\n\(names)",
                  "Eine wartende Sitzung macht keinen Schritt. Jede liest sie erst, wenn du in ihrem Terminal etwas eingibst:\n\(names)"))
    }

    /// How many live sessions work in each folder (by full path), only where two or more do (IDEEN-21 3).
    static func sameFolder(_ live: [ControlSession]) -> [String: Int] {
        Dictionary(grouping: live, by: \.cwd).mapValues(\.count).filter { $0.value >= 2 }
    }
    static func sameFolderText(_ n: Int) -> String {
        L("\(n) sessions in this folder", "\(n) Sitzungen in diesem Ordner")
    }

    /// "running 2 h · 34 steps" (IDEEN-21 2); nil without a start time.
    static func runtime(_ s: ControlSession, now: Date) -> String? {
        guard let start = s.startedAt, start > 0 else { return nil }
        let t = L("running \(span(max(0, Int(now.timeIntervalSince1970 - start))))", "läuft seit \(span(max(0, Int(now.timeIntervalSince1970 - start))))")
        guard let n = s.tools.map({ Int($0) }), n > 0 else { return t }
        return t + (n == 1 ? L(" · 1 step", " · 1 Schritt") : L(" · \(n) steps", " · \(n) Schritte"))
    }

    /// The last hook event in words (IDEEN-26 1), for the tooltip on the state; nil for none, the name itself for an
    /// event this list does not know.
    static func eventText(_ e: String?) -> String? {
        guard let e, !e.isEmpty else { return nil }
        let words: String
        switch e {
        case "SessionStart": words = L("started", "hat begonnen")
        case "UserPromptSubmit": words = L("got a prompt", "hat eine Eingabe bekommen")
        case "PreToolUse": words = L("is about to use a tool", "setzt gleich ein Werkzeug ein")
        case "PostToolUse": words = L("used a tool", "hat ein Werkzeug benutzt")
        case "PostToolUseFailure": words = L("a tool call failed", "ein Werkzeugaufruf ist fehlgeschlagen")
        case "Notification": words = L("asked for attention", "hat um Aufmerksamkeit gebeten")
        case "Stop": words = L("finished its step", "hat ihren Schritt beendet")
        case "SubagentStop": words = L("a helper agent finished", "ein Hilfsagent ist fertig")
        case "PreCompact": words = L("is compacting its context", "verdichtet ihren Kontext")
        case "SessionEnd": words = L("ended", "hat geendet")
        default: words = e
        }
        return L("Last: \(words)", "Zuletzt: \(words)")
    }

    /// "new" for the first five minutes after the start (IDEEN-25 3); a start a little in the future (clocks) counts too.
    static func isNew(_ s: ControlSession, now: Date) -> Bool {
        guard s.live, let start = s.startedAt, start > 0 else { return false }
        return now.timeIntervalSince1970 - start < 300
    }

    /// The tooltip on the runtime (IDEEN-28 3): the process ID, to find it in Activity Monitor; nil without one.
    static func pidHelp(_ s: ControlSession) -> String? {
        guard let p = s.pid, p > 0 else { return nil }
        return L("Process ID \(p), as Activity Monitor shows it", "Prozess-ID \(p), wie die Aktivitätsanzeige sie zeigt")
    }

    /// The pace (IDEEN-25 2): "12 steps/h", once the session has run 30 minutes and made 10 steps; nil before.
    static func pace(_ s: ControlSession, now: Date) -> String? {
        guard let start = s.startedAt, start > 0, let n = s.tools, n >= 10 else { return nil }
        let hours = (now.timeIntervalSince1970 - start) / 3600
        guard hours >= 0.5 else { return nil }
        let r = Int((n / hours).rounded())
        return L("\(r) steps/h", "\(r) Schritte/h")
    }

    /// Permission questions open for 5 minutes or more that were not announced yet (IDEEN-21 1), and the keys to
    /// remember: one per session and question (its start), so a new question later is news again.
    static func newlyAsking(_ all: [ControlSession], seen: Set<String>, minutes: Int = askDelayDefault) -> (announce: [ControlSession], keep: Set<String>) {
        let open = all.filter { $0.live && $0.asking?.kind == "permission" && ($0.askingS ?? 0) >= Double(minutes * 60) }
        let key = { (s: ControlSession) in "\(s.session):\(Int(s.asking?.since ?? 0))" }
        return (open.filter { !seen.contains(key($0)) }, Set(open.map(key)))
    }

    /// Sessions that were live at the last look and have ended or gone now (IDEEN-23 3), without muted ones; and
    /// the IDs to remember (the live ones). `seen` nil is the first look: nothing is announced. A session that
    /// left the list entirely is not named, as nothing is known about it any more.
    static func newlyEnded(_ all: [ControlSession], seen: Set<String>?, muted: Set<String>) -> (announce: [ControlSession], keep: Set<String>) {
        let keep = Set(all.filter(\.live).map(\.session))
        guard let seen else { return ([], keep) }
        return (all.filter { !$0.live && seen.contains($0.session) && !muted.contains($0.session) }, keep)
    }
    static let endedNotifyKey = "sessionControlEndedNotify"
    /// All sessions together went over 8 GB (IDEEN-32 6): announce on the step from under to over, not on the first
    /// look and not again until they were under once more. `heavy` is what to remember for the next look.
    static func memoryCrossed(was: Bool?, now: Bool) -> (announce: Bool, heavy: Bool) {
        (was == false && now, now)
    }
    static let memoryNotifyKey = "sessionControlMemoryNotify"

    /// Sessions waiting 15 minutes or more for a message (IDEEN-27 1), not stuck, no question open, not muted, and not
    /// announced for this wait yet (one key per session and the end of its turn); and the keys to keep. `seen` nil is the
    /// first look: nothing is announced.
    static func newlyLongWaiting(_ all: [ControlSession], seen: Set<String>?, muted: Set<String>, minutes: Int = longWaitDelayDefault) -> (announce: [ControlSession], keep: Set<String>) {
        // Claude Code's idle reminder after a minute sets asking (kind input) and lastAt; only a permission question
        // counts as asked, and the wait is measured from the end of the turn, as `deploys control alert` does.
        let waits = all.filter {
            $0.live && !$0.stuck && $0.state == "waiting" && $0.asking?.kind != "permission"
                && ($0.waitingS ?? Double($0.idleS ?? 0)) >= Double(minutes * 60)
        }
        let key = { (s: ControlSession) in "\(s.session):\(Int(s.waitingSince ?? s.lastAt ?? 0))" }
        let keep = Set(waits.map(key))
        guard let seen else { return ([], keep) }
        return (waits.filter { !seen.contains(key($0)) && !muted.contains($0.session) }, keep)
    }
    static let longWaitNotifyKey = "sessionControlLongWaitNotify"

    /// The keys to announce now, and the keys to remember (only what is still stuck, so the memory stays small).
    static func newlyStuck(_ all: [ControlSession], seen: Set<String>) -> (announce: [ControlSession], keep: Set<String>) {
        let stuck = all.filter { $0.live && $0.stuck }
        return (stuck.filter { !seen.contains(stuckKey($0)) }, Set(stuck.map(stuckKey)))
    }

    /// The ids under which the sessions as they are now would be announced as hanging, asking or waiting. Pure.
    static func noteIds(_ all: [ControlSession]) -> Set<String> {
        Set(all.filter(\.live).flatMap { s -> [String] in
            var ids: [String] = []
            if s.stuck { ids.append("control-stuck-" + stuckKey(s)) }
            if s.asking?.kind == "permission" { ids.append("control-asking-" + s.session) }
            else if s.state == "waiting" && !s.stuck { ids.append("control-wait-" + s.session) }
            return ids
        })
    }
    /// Of the delivered ids, the session notes that no longer hold; every other notification is left alone. Pure.
    static func staleNoteIds(_ delivered: [String], current: Set<String>) -> [String] {
        delivered.filter { id in ["control-stuck-", "control-asking-", "control-wait-"].contains { id.hasPrefix($0) } && !current.contains(id) }
    }

    /// The calls "End calls" ends: those running 60 s or more (as `control abort` without --min-age), listed in its
    /// question and then named with --pid, so a call that starts while the question is open is never ended.
    static func abortCalls(_ s: ControlSession) -> [ControlCall] { s.calls.filter { $0.ageS >= 60 } }
    static func abortArgs(_ s: ControlSession) -> [String] {
        ["control", "abort", s.session] + abortCalls(s).flatMap { ["--pid", String($0.pid)] } + ["--yes"]
    }

    static func abortList(_ s: ControlSession) -> String {
        abortCalls(s).map { "• " + span($0.ageS) + ": " + String(shownCommand($0.command).prefix(100)) }.joined(separator: "\n")
    }
}

@MainActor
final class SessionControlStore: ObservableObject {
    static let shared = SessionControlStore()
    static let notifyKey = "sessionControlStuckNotify"
    private let seenKey = "sessionControlStuckSeen"
    @Published private(set) var sessions: [ControlSession] = []
    /// False until the first answer; an error leaves the list empty and says so.
    @Published private(set) var loaded = false
    @Published private(set) var failed: String?
    /// When the list on screen was read.
    @Published private(set) var loadedAt: Date?
    @Published private(set) var message: String? {
        didSet {
            messageTimer?.cancel()
            guard message != nil else { return }
            // Gone from the screen after 15 s: the log keeps it.
            if let message { Log.write("sessions: \(message)") }
            messageTimer = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if !Task.isCancelled { self?.message = nil }
            }
        }
    }
    private var messageTimer: Task<Void, Never>?
    func clearMessage() { message = nil }
    /// A line under the list, gone after 15 s like every other.
    func say(_ line: String) { message = line }
    @Published var marked: String?   // the session a notification click asked for (SessionMark.swift)
    /// When the global key asked for the next waiting session; the window answers it with its next read.
    @Published var nextWaitingAsked: Date?
    /// The last message sent to each session in this run of the app (IDEEN-19 6); only in memory.
    /// The step count of a session when the last message went to it (IDEEN-28 1).
    @Published private(set) var sentTools: [String: Double] = [:]
    @Published private(set) var lastSent: [String: (text: String, at: Date)] = [:]
    /// Sessions a message is on its way to: its one-click buttons wait, so a second click does not send it twice.
    @Published private(set) var sending: Set<String> = []
    private var task: Task<Void, Never>?
    /// Branch and worktree per session (SessionGit), read in the background while the window is open.
    @Published private(set) var facts: [String: SessionFacts] = [:]
    private var startBranches: [String: String] = [:]
    private var readingFacts = false
    /// Dev servers by folder (SessionPorts.swift), read while the window is open, at most every 20 seconds (lsof).
    @Published private(set) var ports: PortsReport?
    @Published private(set) var portsFailed = false
    private var portsReadAt: Date?
    private var readingPorts = false
    private func readPorts() {
        guard windowOpen, !readingPorts, portsReadAt.map({ Date().timeIntervalSince($0) >= 20 }) ?? true else { return }
        readingPorts = true
        Task {
            // A failed read shows no ports rather than old ones: a stale one could open another session's page.
            let r = try? await Tool.json(["ports", "--json"], as: PortsReport.self, timeout: 60, background: true)
            if r != ports { ports = r }
            if portsFailed != (r == nil) { portsFailed = r == nil }
            portsReadAt = Date()
            readingPorts = false
        }
    }
    private func readFacts(_ live: [ControlSession]) {
        guard windowOpen, !readingFacts else { return }
        readingFacts = true
        let known = startBranches
        Task {
            var all: [String: SessionFacts] = [:]
            for s in live {
                all[s.session] = await SessionGit.facts(cwd: s.cwd, transcript: s.transcript, knownStart: known[s.session])
                all[s.session]?.context = await SessionContext.read(s.transcript, known: facts[s.session]?.context)
            }
            startBranches = all.compactMapValues(\.startBranch)
            if all != facts { facts = all }
            let filled = sessions.map { $0.with(facts[$0.session]?.context) }
            if filled != sessions { sessions = filled }
            readingFacts = false
        }
    }
    /// Sessions whose notifications are off until they end (IDEEN-22 1); kept in the preferences.
    @Published private(set) var muted: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "sessionControlMuted") ?? [])
    /// Sessions kept on top (IDEEN-22 2); kept in the preferences while they live.
    @Published private(set) var pinned: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "sessionControlPinned") ?? [])
    func togglePin(_ s: ControlSession) {
        if pinned.remove(s.session) == nil { pinned.insert(s.session) }
        UserDefaults.standard.set(Array(pinned), forKey: "sessionControlPinned")
    }
    /// The person's own names for sessions (IDEEN-22 3); kept in the preferences while the sessions live.
    @Published private(set) var labels: [String: String] = (UserDefaults.standard.dictionary(forKey: "sessionControlLabels") as? [String: String]) ?? [:]
    func setLabel(_ s: ControlSession, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        labels[s.session] = t.isEmpty ? nil : t
        UserDefaults.standard.set(labels, forKey: "sessionControlLabels")
    }
    /// One test notification (IDEEN-25 7), so the person sees whether macOS shows those of the sessions.
    func testNotification() {
        guard UserDefaults.standard.object(forKey: PrefKeys.sessionNotifications) as? Bool ?? true else {
            message = SessionControlText.testResult(false); return
        }
        Notify.remind(L("Claude Code sessions: test", "Claude-Code-Sitzungen: Test"),
                      L("This is how a session that hangs or waits is announced.", "So wird eine Sitzung gemeldet, die hängt oder wartet."),
                      id: "control-test") { [weak self] ok in self?.message = SessionControlText.testResult(ok) }
    }
    /// Turns the notifications of every muted session back on (IDEEN-26 4).
    func unmuteAll() {
        muted = []
        UserDefaults.standard.set([String](), forKey: "sessionControlMuted")
    }
    /// Removes every own name (IDEEN-25 6), after a question that says how many. Only on this Mac; the sessions
    /// are not touched.
    func clearLabels() {
        guard !labels.isEmpty else { return }
        let a = NSAlert()
        a.messageText = SessionControlText.clearLabelsQuestion(labels.count)
        a.informativeText = L("Only the names on this Mac go; the sessions go on as they are.", "Nur die Namen auf diesem Mac gehen; die Sitzungen laufen weiter wie sie sind.")
        a.addButton(withTitle: L("Keep them", "Behalten"))
        a.addButton(withTitle: L("Remove", "Entfernen"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        labels = [:]
        UserDefaults.standard.set(labels, forKey: "sessionControlLabels")
    }
    /// Mutes every running session (IDEEN-31 6), after a question that says how many: no notifications about
    /// them until they end or are turned back on. Only this Mac's notifications change; the sessions are not touched.
    func muteAll() {
        let n = SessionControlText.unmutedCount(live, muted: muted)
        guard n > 0 else { return }
        let a = NSAlert()
        a.messageText = SessionControlText.muteAllQuestion(n)
        a.informativeText = L("No notifications about them until they end or you turn them back on. The sessions go on as they are.",
                              "Keine Mitteilungen über sie, bis sie enden oder du sie wieder einschaltest. Die Sitzungen laufen weiter wie sie sind.")
        a.addButton(withTitle: L("Keep them on", "Eingeschaltet lassen"))
        a.addButton(withTitle: L("Mute", "Stumm schalten"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        muted.formUnion(live.map(\.session))
        UserDefaults.standard.set(Array(muted), forKey: "sessionControlMuted")
    }
    /// Unpins every session (IDEEN-29 8), after a question that says how many still run pinned. Only the order
    /// on this Mac changes; the sessions are not touched.
    func unpinAll() {
        let n = SessionControlText.pinnedCount(live, pinned: pinned)
        guard n > 0 else { return }
        let a = NSAlert()
        a.messageText = SessionControlText.unpinAllQuestion(n)
        a.informativeText = L("Only the order on this Mac changes; the sessions go on as they are.", "Nur die Reihenfolge auf diesem Mac ändert sich; die Sitzungen laufen weiter wie sie sind.")
        a.addButton(withTitle: L("Keep them", "Behalten"))
        a.addButton(withTitle: L("Unpin", "Lösen"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        pinned = []
        UserDefaults.standard.set([String](), forKey: "sessionControlPinned")
    }
    func toggleMute(_ s: ControlSession) {
        if muted.remove(s.session) == nil { muted.insert(s.session) }
        UserDefaults.standard.set(Array(muted), forKey: "sessionControlMuted")
    }
    private var missing = MissingTracker()
    /// The windows on screen that show sessions; while there is one the list is read every 5 seconds (IDEEN-21 6).
    private var openWindows: Set<String> = []
    var windowOpen: Bool { !openWindows.isEmpty }
    /// Each window speaks for itself, so closing one does not put the other to sleep.
    func window(_ id: String, open: Bool) {
        if open && openWindows.isEmpty { unchanged = 0 }
        if open { openWindows.insert(id) } else { openWindows.remove(id) }
    }

    /// Live sessions from the last answer that worked; none while reading fails (the window shows them grey).
    var live: [ControlSession] { failed == nil ? SessionControlText.live(sessions) : [] }
    var lastLive: [ControlSession] { SessionControlText.live(sessions) }
    var stuckCount: Int { live.filter(\.stuck).count }

    /// One `deploys control list --json` every 20 seconds while the Claude Code line is switched on (every 5 while
    /// the window is open).
    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            var last: [String] = []
            while !Task.isCancelled {
                await self?.refresh()
                let open = self?.windowOpen ?? false
                var secs = SessionControlText.interval(windowOpen: open)
                // Open window, nothing new: 5, then 10, then 20 seconds. Ages and CPU do not count as news.
                let now: [String] = (self?.sessions ?? []).map { s in
                    let ask: String = s.asking?.kind ?? ""
                    return "\(s.session)|\(s.state)|\(s.tools ?? 0)|\(s.pending)|\(s.stuck)|\(ask)"
                }
                if now != last { self?.unchanged = 0 } else if let n = self?.unchanged, n < 2 { self?.unchanged = n + 1 }
                last = now
                if open { secs = min(secs << UInt64(self?.unchanged ?? 0), 20) }
                try? await Task.sleep(nanoseconds: secs * 1_000_000_000)
            }
        }
    }
    /// Reads in a row without news; opening the window starts at 5 seconds again.
    private var unchanged = 0

    private var generation = 0

    func refresh() async {
        // With the Claude Code line off, only the open window reads (it was empty for good otherwise), and nothing is announced.
        let lineOn = UserDefaults.standard.object(forKey: LocalSessionsMonitor.key) as? Bool ?? true
        guard lineOn || windowOpen else { return }
        // Several callers at once: an older, slower answer must not overwrite a newer one.
        generation += 1
        let mine = generation
        do {
            let list = try await Tool.json(["control", "list", "--json"], as: [ControlSession].self, timeout: 30, background: true)
            let s = list.map { $0.with(facts[$0.session]?.context) }
            guard mine == generation else { return }
            if s != sessions { sessions = s }
            readFacts(SessionControlText.live(s))
            readPorts()
            failed = nil; loaded = true; loadedAt = Date()
            Notify.clearAnsweredSessionNotes(keeping: SessionControlText.noteIds(s))
            if lineOn {
                tellEnded(s, muted: muted)
                tellLongWaiting(s, muted: muted)
                tellMemory(SessionControlText.live(s))
            }
            let keep = SessionControlText.pruneMuted(muted, live: SessionControlText.live(s))
            if keep != muted { muted = keep; UserDefaults.standard.set(Array(keep), forKey: "sessionControlMuted") }
            let ids = Set(SessionControlText.live(s).map(\.session))
            // Labels and pins go only after the session was missing in two answers and for 24 h (one odd answer must not wipe them).
            let gone = missing.update(known: Set(labels.keys).union(pinned), live: ids)
            if !gone.isEmpty {
                labels = labels.filter { !gone.contains($0.key) }; UserDefaults.standard.set(labels, forKey: "sessionControlLabels")
                pinned = pinned.subtracting(gone); UserDefaults.standard.set(Array(pinned), forKey: "sessionControlPinned")
            }
            if lineOn {
                tell(s)
                tellLoops(s)
                tellAsking(s)
            }
        } catch {
            // An older read that fails late must not grey out the newer list.
            guard mine == generation else { return }
            // The last list stays, grey, with its age (IDEEN-18 6); it is no longer counted or announced.
            failed = LogTools.maskSecrets(error.localizedDescription); loaded = true
        }
    }

    /// Quiet hours or the hour of pause: nothing is marked as seen then, so it is told afterwards.
    private func blocked(_ d: UserDefaults) -> Bool {
        Notify.held(d) || SessionControlText.isQuiet(d) || SessionControlText.isPaused(until: d.double(forKey: SessionControlText.pauseKey), now: Date())
    }

    /// The first look is the silent baseline, so what already hangs at launch is not announced.
    private func tell(_ s: [ControlSession]) {
        let d = UserDefaults.standard
        let first = d.object(forKey: seenKey) == nil
        if !first && blocked(d) { return }   // a hang that lasts is told after them
        let old = Set(d.stringArray(forKey: seenKey) ?? [])
        let r = SessionControlText.newlyStuck(s, seen: old)
        // Written only when it changed: every write wakes the defaults observers.
        if first || r.keep != old { d.set(Array(r.keep), forKey: seenKey) }
        guard !first, d.object(forKey: PrefKeys.sessionNotifications) as? Bool ?? true, d.object(forKey: Self.notifyKey) as? Bool ?? true else { return }
        for x in SessionControlText.unmuted(r.announce, muted: muted) {
            Notify.remind(L("A Claude Code session hangs", "Eine Claude-Code-Sitzung hängt"),
                          "\(shownName(x)): \(x.reason.map(SessionControlText.reasonText) ?? SessionControlText.state(x))",
                          id: "control-stuck-" + SessionControlText.stuckKey(x))
        }
    }

    /// A session that turns in circles: one notification per loop, as for stuck sessions (first look silent, quiet hours).
    private func tellLoops(_ s: [ControlSession]) {
        let d = UserDefaults.standard, key = "sessionControlLoopSeen"
        let first = d.object(forKey: key) == nil
        if !first && blocked(d) { return }
        let old = Set(d.stringArray(forKey: key) ?? [])
        let now = s.filter(\.live).compactMap { x in SessionControlText.loopKey(x).map { (x, $0) } }
        let keep = Set(now.map(\.1))
        if first || keep != old { d.set(Array(keep), forKey: key) }
        guard !first, d.object(forKey: PrefKeys.sessionNotifications) as? Bool ?? true, d.object(forKey: Self.notifyKey) as? Bool ?? true else { return }
        for (x, k) in now where !old.contains(k) && !muted.contains(x.session) {
            Notify.remind(L("A Claude Code session turns in circles", "Eine Claude-Code-Sitzung dreht sich im Kreis"),
                          "\(shownName(x)): \(SessionControlText.loopHint(x) ?? "")", id: "control-loop-" + k)
        }
    }

    /// How notifications name a session (IDEEN-30 7): its own name if it has one, else the folder.
    private func shownName(_ x: ControlSession) -> String { SessionControlText.notifyName(x, labels: labels, demo: Demo.on) }

    /// A permission question open for 5 minutes: one notification that says where to answer (IDEEN-21 1). Never
    /// answered from here. The first look is the silent baseline, as for stuck sessions.
    private func tellAsking(_ s: [ControlSession]) {
        let d = UserDefaults.standard, key = "sessionControlAskingSeen"
        let first = d.object(forKey: key) == nil
        if !first && blocked(d) { return }
        let old = Set(d.stringArray(forKey: key) ?? [])
        let r = SessionControlText.newlyAsking(s, seen: old, minutes: SessionControlText.delay(d, key: SessionControlText.askDelayKey, fallback: SessionControlText.askDelayDefault))
        if first || r.keep != old { d.set(Array(r.keep), forKey: key) }
        guard !first, d.object(forKey: PrefKeys.sessionNotifications) as? Bool ?? true, d.object(forKey: Self.notifyKey) as? Bool ?? true else { return }
        for x in SessionControlText.unmuted(r.announce, muted: muted) {
            Notify.remind(L("A Claude Code session waits for your answer", "Eine Claude-Code-Sitzung wartet auf deine Antwort"),
                          L("\(shownName(x)): a permission question is open. Answer it in its terminal.",
                            "\(shownName(x)): eine Berechtigungsfrage ist offen. Beantworte sie in ihrem Terminal."),
                          id: "control-asking-" + x.session)
        }
    }

    /// The waits already announced (IDEEN-27 1); nil until the first look.
    private var waitSeen: Set<String>?
    /// "shop has waited 15 min for you": once per wait, only when switched on (off at first).
    private func tellLongWaiting(_ s: [ControlSession], muted: Set<String>) {
        let d = UserDefaults.standard, mins = SessionControlText.delay(d, key: SessionControlText.longWaitDelayKey, fallback: SessionControlText.longWaitDelayDefault)
        let r = SessionControlText.newlyLongWaiting(s, seen: waitSeen, muted: muted, minutes: mins)
        if waitSeen != nil && blocked(d) { return }
        waitSeen = r.keep
        guard !blocked(d), d.bool(forKey: SessionControlText.longWaitNotifyKey), d.object(forKey: PrefKeys.sessionNotifications) as? Bool ?? true else { return }
        for x in r.announce {
            Notify.remind(L("A Claude Code session waits for you", "Eine Claude-Code-Sitzung wartet auf dich"),
                          mins == 0 ? L("\(shownName(x)) is waiting for a message.", "\(shownName(x)) wartet auf eine Nachricht.")
                              : L("\(shownName(x)) has waited \(mins) minutes for a message.", "\(shownName(x)) wartet seit \(mins) Minuten auf eine Nachricht."),
                          id: "control-wait-" + x.session)
        }
    }

    /// Whether all sessions held over 8 GB at the last look (IDEEN-32 6); nil until the first look.
    private var memoryWasHeavy: Bool?
    /// "Claude Code sessions use over 8 GB": once per crossing, only when switched on (off at first).
    private func tellMemory(_ live: [ControlSession]) {
        let r = SessionControlText.memoryCrossed(was: memoryWasHeavy, now: SessionControlText.memoryHeavy(live))
        let d = UserDefaults.standard
        if r.announce && blocked(d) { return }
        memoryWasHeavy = r.heavy
        guard r.announce, d.bool(forKey: SessionControlText.memoryNotifyKey), d.object(forKey: PrefKeys.sessionNotifications) as? Bool ?? true else { return }
        Notify.remind(L("Claude Code sessions use a lot of memory", "Claude-Code-Sitzungen brauchen viel Speicher"),
                      L("Together over 8 GB. A session you no longer need frees memory.",
                        "Zusammen über 8 GB. Eine Sitzung, die du nicht mehr brauchst, gibt Speicher frei."),
                      id: "control-memory")
    }

    /// The sessions live at the last look (IDEEN-23 3); nil until the first look, which announces nothing.
    private var liveSeen: Set<String>?
    /// "shop is done": one notification when a session ends, only when switched on (off at first); not for muted ones.
    private func tellEnded(_ s: [ControlSession], muted: Set<String>) {
        let r = SessionControlText.newlyEnded(s, seen: liveSeen, muted: muted)
        let d = UserDefaults.standard
        if let seen = liveSeen, blocked(d) { liveSeen = seen.union(r.keep); return }
        liveSeen = r.keep
        guard !blocked(d), d.bool(forKey: SessionControlText.endedNotifyKey), d.object(forKey: PrefKeys.sessionNotifications) as? Bool ?? true else { return }
        for x in r.announce {
            Notify.remind(L("A Claude Code session has ended", "Eine Claude-Code-Sitzung ist beendet"),
                          L("\(shownName(x)) is done.", "\(shownName(x)) ist fertig."),
                          id: "control-ended-" + x.session)
        }
    }

    static func confirmSecret() -> Bool {
        let a = NSAlert()
        a.messageText = L("Send a message that looks like a key?", "Nachricht senden, die nach einem Schlüssel aussieht?")
        a.informativeText = SessionControlText.secretWarning
        a.addButton(withTitle: L("Edit", "Bearbeiten"))
        a.addButton(withTitle: L("Send anyway", "Trotzdem senden"))
        return a.runModal() == .alertSecondButtonReturn
    }

    /// True when `control send` took it; the message sheet keeps the text as a draft otherwise.
    @discardableResult
    func send(_ s: ControlSession, text: String, reread: Bool = true) async -> Bool {
        sending.insert(s.session); defer { sending.remove(s.session) }
        let ok = await act(["control", "send", s.session, text], done: SessionControlText.sentDone(live.first { $0.session == s.session } ?? s), reread: reread)
        if ok { lastSent[s.session] = (text, Date()); sentTools[s.session] = s.tools ?? 0 }
        return ok
    }

    /// One message to every waiting session (IDEEN-21 4), after a question that names them; one by one.
    /// False when nothing was sent (cancelled): the sheet keeps the text as a draft then.
    @discardableResult func sendAll(_ targets: [ControlSession], text: String) async -> Bool {
        guard !targets.isEmpty else { return false }
        let q = SessionControlText.allQuestion(targets)
        let a = NSAlert()
        a.messageText = q.title; a.informativeText = q.info
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.addButton(withTitle: L("Queue for all", "Für alle vormerken"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return false }
        // Here and only here: a key-like text never goes to many sessions unasked.
        if SessionControlText.looksSecret(text) && !Self.confirmSecret() { return false }
        var failed: [(String, String)] = []
        for s in targets {
            if await !send(s, text: text, reread: false) { failed.append((Demo.mask(s.folder), message ?? "")) }
        }
        message = SessionControlText.sendAllSummary(total: targets.count, failed: failed)
        // One read for the whole round, not one after each session.
        await refresh()
        return true
    }

    /// Asks every stuck session to stop and report (IDEEN-26 3), after one question that names them all.
    func stopAll() async {
        guard let q = SessionControlText.stopAllQuestion(live) else { return }
        let targets = live.filter(\.stuck)
        let a = NSAlert()
        a.messageText = q.title; a.informativeText = q.info
        a.addButton(withTitle: L("Keep working", "Weiterarbeiten lassen"))
        a.addButton(withTitle: L("Ask all to stop", "Alle stoppen lassen")).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        var asked = 0
        var failed: [(folder: String, error: String)] = []
        for s in targets {
            if await act(["control", "send", s.session, "--stop"], done: "", reread: false) { asked += 1 }
            else { failed.append((s.folder, message ?? "")) }
        }
        message = SessionControlText.stopAllSummary(asked: asked, total: targets.count, failed: failed)
        await refresh()
    }

    /// Asks first: the session stops what it is doing at its next step (IDEEN-18 3).
    func stop(_ s: ControlSession) async {
        let q = SessionControlText.stopQuestion(s)
        let a = NSAlert()
        a.messageText = q.title; a.informativeText = q.info
        a.addButton(withTitle: L("Keep working", "Weiterarbeiten lassen"))
        a.addButton(withTitle: L("Ask to stop", "Stoppen lassen")).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        await act(["control", "send", s.session, "--stop"], done: SessionControlText.stopDone(s))
    }

    /// The stuck limits in force (IDEEN-20 7); only reads.
    func limits() async -> Result<[String: Double], Error> {
        do { return .success(try await Tool.json(["control", "limit", "--json"], as: [String: Double].self, timeout: 30)) }
        catch { return .failure(error) }
    }

    /// The ended sessions per folder (IDEEN-23 control 11); only reads.
    func history(days: Int) async -> Result<[ControlHistoryRow], Error> {
        do { return .success(try await Tool.json(SessionControlText.historyArgs(days: days), as: [ControlHistoryRow].self, timeout: 30)) }
        catch { return .failure(error) }
    }

    /// What was handed to the session, the last 20 (IDEEN-20 3); only reads.
    func log(_ s: ControlSession) async -> Result<ControlLog, Error> {
        do { return .success(try await Tool.json(["control", "log", s.session, "--last", "20", "--json"], as: ControlLog.self, timeout: 30)) }
        catch { return .failure(error) }
    }

    /// Takes back the messages the session has not read yet (IDEEN-20 2): asks first, then `deploys control unsend`.
    func unsend(_ session: String, folder: String) async {
        let a = NSAlert()
        a.messageText = L("Withdraw the unread message to “\(Demo.mask(folder))”?", "Ungelesene Nachricht an „\(Demo.mask(folder))“ zurückziehen?")
        a.informativeText = L("Messages the session has not read yet are removed. One it has already read stays read.",
                              "Nachrichten, die die Sitzung noch nicht gelesen hat, werden entfernt. Eine schon gelesene bleibt gelesen.")
        a.addButton(withTitle: L("Keep it", "Behalten"))
        a.addButton(withTitle: L("Withdraw", "Zurückziehen"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        let ok = await act(["control", "unsend", session], done: L("Unread messages to \(Demo.mask(folder)) withdrawn (if any still waited).",
                                                                 "Ungelesene Nachrichten an \(Demo.mask(folder)) zurückgezogen (falls noch welche warteten)."))
        if ok { lastSent[session] = nil }
    }

    /// Ends the Bash calls running over 60 s: only after a click and a confirmation listing them.
    func abort(_ s: ControlSession) async {
        guard !SessionControlText.abortCalls(s).isEmpty else { return }
        let a = NSAlert()
        a.messageText = L("End the running commands of “\(Demo.mask(s.folder))”?", "Laufende Befehle von „\(Demo.mask(s.folder))“ beenden?")
        a.informativeText = L("These Bash calls are ended (those running over 60 s) and the session is told why:\n\(SessionControlText.abortList(s))",
                              "Diese Bash-Aufrufe werden beendet (die länger als 60 s laufen) und die Sitzung erfährt den Grund:\n\(SessionControlText.abortList(s))")
        a.addButton(withTitle: L("Keep running", "Weiterlaufen lassen"))
        a.addButton(withTitle: L("End calls", "Aufrufe beenden")).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        await act(SessionControlText.abortArgs(s), done: L("Calls of \(Demo.mask(s.folder)) ended.", "Aufrufe von \(Demo.mask(s.folder)) beendet."))
    }

    @discardableResult
    private func act(_ args: [String], done: String, reread: Bool = true) async -> Bool {
        var ok = false
        do { _ = try await Tool.run(args, timeout: 30); message = done; ok = true }
        catch { message = LogTools.maskSecrets(error.localizedDescription) }
        if reread { await refresh() }
        return ok
    }
}

struct SessionControlView: View {
    @ObservedObject var store = SessionControlStore.shared
    @State private var composing: ControlSession?
    /// The session whose changes are shown.
    @State private var changesFor: ControlSession?
    @State private var text = ""
    /// The "Handed over" sheet (IDEEN-20 3): the session, and its lines once read (or the error).
    @State private var logFor: ControlSession?
    @State private var logLines: [String]?
    @State private var logError: String?
    /// The last handovers shown in the message sheet (IDEEN-21 8); nil while they are read.
    @State private var recent: [String]?
    /// The session being named, and the name being typed (IDEEN-22 3).
    @State private var labelFor: ControlSession?
    @State private var labelText = ""
    /// The limits popover (IDEEN-20 7): its lines once read, or the error.
    @State private var showLimits = false
    /// The history per folder (IDEEN-23 control 11): the sheet, its rows once read, or the error.
    @State private var showHistory = false
    @State private var historyRows: [ControlHistoryRow]?
    @State private var historyError: String?
    @State private var historyDays = 0
    @State private var limitLines: [String]?
    @State private var limitsError: String?
    /// The sheet for one message to all waiting sessions (IDEEN-21 4).
    @State private var composingAll = false
    @State private var unpicked: Set<String> = []   // unticked in the "all waiting" sheet
    /// The draft slot of the message to all waiting sessions, next to the ones per session.
    static let allDraft = "all-waiting"
    /// Only the sessions that hang (IDEEN-18 5); remembered.
    @AppStorage("sessionControlOnlyStuck") private var onlyStuck = false
    /// Only the waiting sessions (IDEEN-22 5); one of the two switches at a time.
    @AppStorage("sessionControlOnlyWaiting") private var onlyWaitingOn = false
    /// "folder" (the usual order), "idle": longest idle first (IDEEN-19 3), "load": most CPU first (IDEEN-23 4), or "new": latest started first (IDEEN-24 2); remembered.
    @AppStorage("sessionControlSort") private var sortOrder = "folder"
    /// Cancelled messages by session ID (IDEEN-23 2), found again when the sheet opens; only while the app runs.
    @State private var drafts: [String: String] = [:]
    /// Notifications paused until this time (IDEEN-24 6); 0: not paused.
    @AppStorage(SessionControlText.pauseKey) private var pausedUntil: Double = 0
    /// A reminder for a session waiting 15 minutes (IDEEN-27 1); off at first.
    @AppStorage(SessionControlText.longWaitNotifyKey) private var longWaitNotify = false
    /// A notification when a session ends (IDEEN-23 3); off at first.
    @AppStorage(SessionControlText.endedNotifyKey) private var endedNotify = false
    @AppStorage(SessionControlText.askDelayKey) private var askDelay = SessionControlText.askDelayDefault
    @AppStorage(SessionControlText.longWaitDelayKey) private var longWaitDelay = SessionControlText.longWaitDelayDefault
    @AppStorage(SessionControlText.memoryNotifyKey) private var memoryNotify = false
    /// Only the sessions of one origin (IDEEN-25 4); "" for all. Not remembered: the origins change.
    @State private var originFilter = ""
    /// The "Just ended" sessions the person hid (IDEEN-27 7); only while the window is open.
    @State private var hiddenEnded: Set<String> = []
    /// Only the pinned sessions (IDEEN-27 5); remembered.
    @AppStorage("sessionControlOnlyPinned") private var onlyPinnedOn = false
    /// The waiting sessions right under the stuck ones (IDEEN-25 8); remembered.
    @AppStorage("sessionControlWaitingFirst") private var waitingFirstOn = false
    /// Hide the quiet sessions (IDEEN-23 5); remembered.
    @AppStorage("sessionControlHideQuiet") private var hideQuiet = false
    /// The person's own templates, one per line (IDEEN-23 1); only on this Mac.
    @AppStorage("sessionControlTemplates") private var customTemplates = ""
    /// The search over folder, state and command (IDEEN-19 2); ⌘F puts the cursor in it.
    @State private var search = ""
    /// The last searches (IDEEN-32 3), newest first, one per line; only on this Mac.
    @AppStorage("sessionControlSearches") private var recentSearches = ""
    @FocusState private var searchFocused: Bool

    /// Sends the comments on a diff; nil once the session has ended.
    private func sender(_ s: ControlSession) -> (@MainActor (String) async -> Bool)? {
        guard s.live else { return nil }
        return { await store.send(s, text: $0) }
    }

    private var listView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Claude Code sessions", "Claude-Code-Sitzungen")).font(.title2.bold())
                if !store.live.isEmpty { Text(SessionControlText.counts(store.live)).foregroundStyle(.secondary) }
                if let u = SessionControlText.unreadNote(store.live) {
                    Label(u, systemImage: "envelope.badge").font(.caption).foregroundStyle(.blue)
                        .help(L("A session reads a message at its next step; a waiting one once you type in its terminal",
                                "Eine Sitzung liest eine Nachricht bei ihrem nächsten Schritt; eine wartende, wenn du in ihrem Terminal etwas eingibst"))
                }
                Spacer()
                if let at = store.loadedAt {
                    TimelineView(.periodic(from: .now, by: 5)) { ctx in
                        Text(SessionControlText.updatedText(at, now: ctx.date)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !store.live.isEmpty {
                    Button { Pasteboard.copy(SessionControlText.report(store.live, labels: store.labels, demo: Demo.on)) } label: { Image(systemName: "doc.on.clipboard") }
                        .buttonStyle(.borderless)
                        .help(L("Copy all sessions as a short Markdown list (commands masked, no session IDs); right-click for the folder paths",
                                "Alle Sitzungen als kurze Markdown-Liste kopieren (Befehle maskiert, ohne Sitzungs-IDs); Rechtsklick für die Ordnerpfade"))
                        // The folder paths of all running sessions (IDEEN-31 7); not in demo mode.
                        .contextMenu {
                            if let paths = SessionControlText.folderPaths(store.live, demo: Demo.on) {
                                Button(L("Copy all folder paths", "Alle Ordnerpfade kopieren")) { Pasteboard.copy(paths) }
                            }
                        }
                        .accessibilityLabel(L("Copy report", "Bericht kopieren"))
                }
                if let cmds = SessionControlText.runningText(store.live) {
                    Button { Pasteboard.copy(cmds) } label: { Image(systemName: "terminal") }
                        .buttonStyle(.borderless)
                        .help(L("Copy the running commands of all sessions, one per line with the folder (masked)",
                                "Die laufenden Befehle aller Sitzungen kopieren, je Zeile mit dem Ordner (maskiert)"))
                        .accessibilityLabel(L("Copy the running commands", "Laufende Befehle kopieren"))
                }
                Button(L("History", "Verlauf")) { historyRows = nil; historyError = nil; showHistory = true }
                    .controlSize(.small)
                    .help(L("Ended sessions per folder: time, steps, failures", "Beendete Sitzungen je Ordner: Zeit, Schritte, Fehlschläge"))
                    .sheet(isPresented: $showHistory) { historySheet }
                Button { limitLines = nil; limitsError = nil; showLimits = true } label: { Image(systemName: "timer") }
                    .buttonStyle(.borderless)
                    .help(L("How long a Bash call may run before the session counts as stuck", "Wie lange ein Bash-Aufruf laufen darf, bevor die Sitzung als hängend gilt"))
                    .accessibilityLabel(L("Stuck limits", "Grenzen fürs Hängen"))
                    .popover(isPresented: $showLimits) { limitsPopover }
                if store.stuckCount > 0 {
                    Button(L("Copy stuck", "Hängende kopieren")) { Pasteboard.copy(SessionControlText.stuckText(store.live)) }
                        .controlSize(.small)
                        .help(L("Copy the rows of the stuck sessions as text for a chat (secrets masked)",
                                "Die Zeilen der hängenden Sitzungen als Text für einen Chat kopieren (Geheimnisse maskiert)"))
                }
                if SessionControlText.stopAllQuestion(store.live) != nil {
                    Button(L("Ask all stuck to stop …", "Alle hängenden stoppen lassen …")) { Task { await store.stopAll() } }
                        .controlSize(.small)
                        .help(L("Asks every stuck session to stop and report; asks first and names them. Nothing is ended by force.",
                                "Bittet jede hängende Sitzung, anzuhalten und zu berichten; fragt vorher und nennt sie. Nichts wird gewaltsam beendet."))
                }
                if let next = SessionControlText.longestWaiting(store.live) {
                    Button(L("Next waiting", "Nächste wartende")) { text = drafts[next.session] ?? ""; composing = next }
                        .controlSize(.small).keyboardShortcut("j")
                        .help(L("Opens the message to the session that has waited longest (⌘J); it is sent only with Send",
                                "Öffnet die Nachricht an die Sitzung, die am längsten wartet (⌘J); gesendet wird erst mit Senden"))
                }
                if SessionControlText.waitingTargets(store.live).count >= 2 {
                    Button(L("Message all waiting …", "Allen wartenden schreiben …")) { text = drafts[Self.allDraft] ?? ""; unpicked = []; composingAll = true }
                        .controlSize(.small)
                        .help(L("Queues one message for every waiting session; asks first and names them", "Merkt eine Nachricht für jede wartende Sitzung vor; fragt vorher und nennt sie"))
                }
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    if let q = SessionControlText.quietNote(now: ctx.date) {
                        Label(q, systemImage: "moon").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).keyboardShortcut("r")
                    .help(L("Read the sessions now (⌘R); otherwise every 5 seconds while this window is open", "Sitzungen jetzt lesen (⌘R); sonst alle 5 Sekunden, solange dieses Fenster offen ist"))
                    .accessibilityLabel(L("Reload", "Neu laden"))
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    if let p = SessionControlText.pauseText(until: pausedUntil, now: ctx.date) {
                        Button { pausedUntil = 0 } label: { Label(p, systemImage: "bell.slash") }
                            .controlSize(.small)
                            .help(L("Click to turn the notifications of the sessions back on", "Klicken schaltet die Mitteilungen der Sitzungen wieder ein"))
                    }
                }
                Menu {
                    Toggle(L("Remind me of waiting sessions (once)", "An wartende Sitzungen erinnern (einmal)"), isOn: $longWaitNotify)
                    Picker(L("Remind after", "Erinnern nach"), selection: $longWaitDelay) {
                        ForEach(SessionControlText.delayChoices, id: \.self) { Text(SessionControlText.delayLabel($0)).tag($0) }
                    }
                    Picker(L("Permission question after", "Berechtigungsfrage nach"), selection: $askDelay) { ForEach(SessionControlText.delayChoices, id: \.self) { Text(SessionControlText.delayLabel($0)).tag($0) } }
                    Toggle(L("Tell me when a session ends", "Melden, wenn eine Sitzung endet"), isOn: $endedNotify)
                    Toggle(L("Tell me about high memory (over 8 GB together)", "Bei viel Speicher melden (zusammen über 8 GB)"), isOn: $memoryNotify)
                    Divider()
                    Button(L("Pause notifications for an hour", "Mitteilungen eine Stunde pausieren")) { pausedUntil = Date().timeIntervalSince1970 + 3600 }
                    Button(L("Send a test notification", "Test-Mitteilung senden")) { store.testNotification() }
                } label: {
                    Label(L("Notifications", "Mitteilungen"), systemImage: "bell")
                }
                .controlSize(.small).fixedSize()
                .help(L("Which notifications the sessions send; muted sessions send none", "Welche Mitteilungen die Sitzungen senden; stumm geschaltete keine"))
                if store.live.count > 1 {
                    Picker(L("Sort", "Sortieren"), selection: $sortOrder) {
                        Text(L("By folder", "Nach Ordner")).tag("folder")
                        Text(L("Longest idle first", "Am längsten still zuerst")).tag("idle")
                        Text(L("Most load first", "Höchste Last zuerst")).tag("load")
                        Text(L("Newest first", "Neueste zuerst")).tag("new")
                        Text(L("By name", "Nach Name")).tag("name")
                        Text(L("Most steps first", "Nach Schritten")).tag("steps")
                        Text(L("Longest running first", "Am längsten laufend")).tag("old")
                        Text(L("Most memory first", "Höchster Speicher zuerst")).tag("memory")
                    }
                    .labelsHidden().fixedSize().controlSize(.small)
                    .help(L("The order of the sessions; the stuck ones stay on top; ⌘] and ⌘[ pick the next or previous",
                            "Reihenfolge der Sitzungen; hängende bleiben oben; ⌘] und ⌘[ wählen die nächste oder vorige"))
                    // ⌘] and ⌘[ step through the orders (IDEEN-32 8).
                    .background {
                        Button("") { sortOrder = SessionControlText.nextSort(sortOrder, by: 1) }.keyboardShortcut("]").hidden()
                        Button("") { sortOrder = SessionControlText.nextSort(sortOrder, by: -1) }.keyboardShortcut("[").hidden()
                    }
                }
                if !store.live.isEmpty {
                    Toggle(SessionControlText.onlyStuckTitle(store.stuckCount), isOn: Binding(get: { onlyStuck }, set: { onlyStuck = $0; if $0 { onlyWaitingOn = false } }))
                        .toggleStyle(.button).controlSize(.small)
                        .help(L("Show only the sessions that hang", "Nur die Sitzungen zeigen, die hängen"))
                    Toggle(SessionControlText.onlyWaitingTitle(SessionControlText.onlyWaiting(store.live, true).count),
                           isOn: Binding(get: { onlyWaitingOn }, set: { onlyWaitingOn = $0; if $0 { onlyStuck = false } }))
                        .toggleStyle(.button).controlSize(.small)
                        .help(L("Show only the sessions that wait for a message", "Nur die Sitzungen zeigen, die auf eine Nachricht warten"))
                    let origins = SessionControlText.origins(store.live)
                    if origins.count >= 2 {
                        Picker(L("Origin", "Herkunft"), selection: $originFilter) {
                            Text(L("All origins", "Alle Herkünfte")).tag("")
                            ForEach(origins, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden().fixedSize().controlSize(.small)
                        .help(L("Only the sessions from one place: the terminal, an editor or the desktop app", "Nur die Sitzungen von einem Ort: Terminal, Editor oder Desktop-App"))
                    }
                    let pinnedLive = store.live.filter { store.pinned.contains($0.session) }.count
                    if pinnedLive > 0 {
                        Toggle(SessionControlText.onlyPinnedTitle(pinnedLive), isOn: $onlyPinnedOn)
                            .toggleStyle(.button).controlSize(.small)
                            .help(L("Show only the pinned sessions", "Nur die angehefteten Sitzungen zeigen"))
                    }
                    Toggle(L("Waiting first", "Wartende zuerst"), isOn: $waitingFirstOn)
                        .toggleStyle(.button).controlSize(.small)
                        .help(L("Put the sessions that wait for a message right under the stuck ones", "Die Sitzungen, die auf eine Nachricht warten, direkt unter die hängenden stellen"))
                    Toggle(L("Hide quiet", "Ruhige ausblenden"), isOn: $hideQuiet)
                        .toggleStyle(.button).controlSize(.small)
                        .help(L("Hide sessions that did nothing for over 2 hours and wait for nothing; pinned ones stay",
                                "Sitzungen ausblenden, die seit über 2 Stunden nichts getan haben und auf nichts warten; angeheftete bleiben"))
                }
            }
            if let m = store.message {
                HStack {
                    Text(m).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    Button { store.clearMessage() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                        .accessibilityLabel(L("Hide message", "Meldung ausblenden"))
                }
            }
            if store.live.count > 1 || !search.isEmpty {
                HStack {
                    TextField(L("Search folder, name, state or command", "Ordner, Name, Zustand oder Befehl suchen"), text: $search)
                        .textFieldStyle(.roundedBorder).focused($searchFocused)
                        .background(Button("") { searchFocused = true }.keyboardShortcut("f").hidden())
                        // Esc empties the search (IDEEN-26 8), as in the main window's list.
                        .onExitCommand { if EscapeClear.applies(search: search, onlyChanged: false) { search = "" } }
                        .onSubmit { recentSearches = SessionControlText.rememberSearch(search, history: recentSearches) }
                        .help(L("⌘F; every word must appear; is:stuck, is:waiting, is:working, is:asking, is:quiet, is:heavy, is:unread, is:long and is:bash test the state, steps>50, cpu>100 and failed>3 the figures, is:named, is:pinned and is:muted what is kept here; tool:bash the last step, dir:shop only the folder",
                                "⌘F; jedes Wort muss vorkommen; is:stuck, is:waiting, is:working, is:asking, is:quiet, is:heavy, is:unread, is:long und is:bash prüfen den Zustand, steps>50, cpu>100 und failed>3 die Zahlen, is:named, is:pinned und is:muted das hier Gemerkte; tool:bash den letzten Schritt, dir:shop nur den Ordner"))
                    if !recentSearches.isEmpty {
                        Menu {
                            ForEach(SessionControlText.searchList(recentSearches), id: \.self) { q in Button(q) { search = q } }
                            Divider()
                            Button(L("Forget them", "Vergessen")) { recentSearches = "" }
                        } label: { Image(systemName: "clock.arrow.circlepath") }
                            .menuStyle(.borderlessButton).fixedSize()
                            .help(L("The last searches (↩ in the field keeps one)", "Die letzten Suchen (↩ im Feld merkt eine)"))
                            .accessibilityLabel(L("Last searches", "Letzte Suchen"))
                    }
                    if let n = SessionControlText.searchCount(store.live, search, labels: store.labels, demo: Demo.on, pinned: store.pinned, muted: store.muted) {
                        Text(n).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .help(L("Sessions the search finds, of all running ones", "Sitzungen, die die Suche findet, von allen laufenden"))
                    }
                }
            }
            if let e = store.failed {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(SessionControlText.failedNote(e, loadedAt: store.loadedAt, now: Date())).foregroundStyle(.secondary)
                        Text(SessionControlText.failedHint(e)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                    Button(L("Reload", "Neu laden")) { Task { await store.refresh() } }
                }
                if !store.lastLive.isEmpty {
                    ScrollView { VStack(spacing: 8) { ForEach(store.lastLive) { row($0) } }.disabled(true) }
                        .saturation(0)
                        .help(L("The last list that could be read; the actions wait for a fresh one", "Die letzte Liste, die lesbar war; die Aktionen warten auf eine frische"))
                }
            } else if store.loaded && store.live.isEmpty {
                Text(L("No session reports in. To see every session here:", "Keine Sitzung meldet sich. So erscheint hier jede Sitzung:")).foregroundStyle(.secondary)
                SessionControlSetup { await store.refresh() }
            } else {
                MarkedScroll(marked: store.marked, loaded: store.loaded) {
                    VStack(spacing: 8) {
                        let ordered = SessionControlText.waitingFirst(SessionControlText.pinnedFirst(SessionControlText.ordered(store.live, by: sortOrder, labels: store.labels, demo: Demo.on), pinned: store.pinned), waitingFirstOn)
                        let found = SessionControlText.onlyPinned(SessionControlText.byOrigin(SessionControlText.onlyWaiting(SessionControlText.shown(ordered, onlyStuck: onlyStuck), onlyWaitingOn), originFilter), onlyPinnedOn, pinned: store.pinned)
                            .filter {
                                SessionControlText.matches($0, search, label: SessionControlText.label($0, labels: store.labels, demo: Demo.on),
                                                           pinned: store.pinned.contains($0.session), muted: store.muted.contains($0.session))
                            }
                        let quiet = SessionControlText.hidingQuiet(found, hideQuiet, pinned: store.pinned.union([store.marked ?? ""]))
                        let shown = SessionControlText.withMarked(store.marked, quiet.shown, of: ordered)
                        ForEach(shown) { row($0).background(store.marked == $0.session ? Color.accentColor.opacity(0.15) : .clear) }
                        if quiet.hidden > 0 {
                            HStack {
                                Text(SessionControlText.quietHidden(quiet.hidden)).font(.caption).foregroundStyle(.secondary)
                                Button(L("Show them", "Zeigen")) { hideQuiet = false }.controlSize(.small)
                            }
                        }
                        if shown.isEmpty && quiet.hidden == 0 && !store.live.isEmpty {
                            VStack(spacing: 6) {
                                Text(onlyStuck && store.stuckCount == 0 ? L("No session hangs.", "Keine Sitzung hängt.")
                                     : L("No session matches the search and filters.", "Keine Sitzung passt zu Suche und Filtern.")).foregroundStyle(.secondary)
                                Button(L("Reset filters", "Filter zurücksetzen")) {
                                    search = ""; onlyStuck = false; onlyWaitingOn = false; originFilter = ""; onlyPinnedOn = false
                                }.controlSize(.small)
                            }
                        }
                    }
                }
            }
            if store.failed == nil && store.portsFailed {
                Text(L("Dev-server ports could not be read. In the terminal: deploys ports", "Die Ports der Dev-Server ließen sich nicht lesen. Im Terminal: deploys ports"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if store.failed == nil, let m = SessionControlText.mutedNote(store.muted, live: store.live) {
                HStack {
                    Label(m, systemImage: "bell.slash").font(.caption).foregroundStyle(.secondary)
                    Button(L("Turn all back on", "Alle wieder einschalten")) { store.unmuteAll() }
                        .controlSize(.small).buttonStyle(.link)
                }
            }
            if store.labels.count >= 2 && !Demo.on {
                Button(L("Remove all names …", "Alle Namen entfernen …")) { store.clearLabels() }
                    .controlSize(.small).buttonStyle(.link)
                    .help(L("The own names of the sessions, on this Mac only; asks first", "Die eigenen Namen der Sitzungen, nur auf diesem Mac; fragt vorher"))
            }
            if store.failed == nil, SessionControlText.unmutedCount(store.live, muted: store.muted) >= 2 {
                Button(L("Mute all …", "Alle stumm schalten …")) { store.muteAll() }
                    .controlSize(.small).buttonStyle(.link)
                    .help(L("No notifications about the running sessions until they end; asks first",
                            "Keine Mitteilungen über die laufenden Sitzungen, bis sie enden; fragt vorher"))
            }
            if SessionControlText.pinnedCount(store.live, pinned: store.pinned) >= 2 {
                Button(L("Unpin all …", "Alle lösen …")) { store.unpinAll() }
                    .controlSize(.small).buttonStyle(.link)
                    .help(L("Unpin all pinned sessions, on this Mac only; asks first", "Alle angehefteten Sitzungen lösen, nur auf diesem Mac; fragt vorher"))
            }
            if store.failed == nil, let t = SessionControlText.totals(store.live) {
                let warn = SessionControlText.memoryHeavy(store.live)
                Text(warn ? t + " · " + SessionControlText.memoryWarning : t).font(.caption.monospacedDigit())
                    .foregroundStyle(warn ? Color.orange : Color.secondary)
                    .help(L("The sessions and everything that runs under them, added up", "Die Sitzungen und alles, was unter ihnen läuft, zusammengezählt"))
            }
            if store.failed == nil {
                let ended = SessionControlText.unhiddenEnded(SessionControlText.recentlyEnded(store.sessions, now: Date()), hidden: hiddenEnded)
                if !ended.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(SessionControlText.endedTitle(ended.count)).font(.caption.weight(.semibold))
                            Button(L("Hide", "Ausblenden")) { hiddenEnded.formUnion(ended.map(\.session)) }
                                .buttonStyle(.link).controlSize(.small)
                                .help(L("Hide these until another session ends", "Diese ausblenden, bis eine weitere Sitzung endet"))
                            if !Demo.on, let all = SessionControlText.resumeAll(ended) {
                                Button(L("Copy the commands to resume", "Befehle zum Fortsetzen kopieren")) { Pasteboard.copy(all) }
                                    .buttonStyle(.link).controlSize(.small)
                                    .help(L("One line per session: cd into its folder and claude --resume; only copied, nothing runs",
                                            "Eine Zeile je Sitzung: in ihren Ordner wechseln und claude --resume; nur kopiert, nichts läuft"))
                            }
                        }
                        ForEach(ended) { e in
                            Text(SessionControlText.endedFull(e, now: Date())).font(.caption)
                                // Right-click: the command that resumes it (IDEEN-27 3); only copied.
                                .contextMenu {
                                    if let c = SessionControlText.resumeCommand(e) {
                                        Button(L("Copy the command to resume it", "Befehl zum Fortsetzen kopieren")) { Pasteboard.copy(c) }
                                    }
                                    // And its folder path (IDEEN-31 5), as on a running row; not in demo mode.
                                    if let p = SessionControlText.copyablePath(e, demo: Demo.on) {
                                        Button(L("Copy the folder path", "Ordnerpfad kopieren")) { Pasteboard.copy(p) }
                                    }
                                    // Just this line (IDEEN-32 5), not all of them as "Hide" does.
                                    Divider()
                                    Button(L("Hide only this one", "Nur diese ausblenden")) { hiddenEnded.insert(e.session) }
                                }
                        }
                    }
                    .foregroundStyle(.secondary).opacity(0.7)
                }
            }
            Text(L("Messages are plain text the session reads at its next step; a waiting one once you type in its terminal. Nothing here approves a permission prompt.",
                   "Nachrichten sind Text, den die Sitzung beim nächsten Schritt liest; eine wartende, wenn du in ihrem Terminal etwas eingibst. Hier wird keine Berechtigungsabfrage bestätigt."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// "list" or "board" (app/SessionBoard.swift); remembered.
    @AppStorage("sessionControlView") private var viewMode = "list"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SessionViewSwitch(mode: $viewMode)
            if viewMode == "board" { SessionBoardView(store: store) { viewMode = "list" } } else { listView }
        }
        .padding(16).frame(minWidth: 520, minHeight: 320)
        .modifier(AnswerNextWaiting(store: store, busy: composing != nil || composingAll) { text = drafts[$0.session] ?? ""; composing = $0 })
        .navigationTitle(SessionControlText.windowTitle(store.live, paused: SessionControlText.isPaused(until: pausedUntil, now: Date())))
        .task { store.window("sessions", open: true); store.start(); await store.refresh() }
        .alert(L("Name this session", "Diese Sitzung benennen"), isPresented: Binding(get: { labelFor != nil }, set: { if !$0 { labelFor = nil } })) {
            TextField(L("e.g. Login rework", "z. B. Umbau Login"), text: $labelText)
            Button(L("Cancel", "Abbrechen"), role: .cancel) { labelFor = nil }
            Button(L("Save", "Sichern")) { if let s = labelFor { store.setLabel(s, labelText) }; labelFor = nil }
        } message: {
            Text(L("Kept on this Mac only and hidden in demo mode. Empty removes it.", "Bleibt nur auf diesem Mac und ist im Demo-Modus verborgen. Leer entfernt ihn."))
        }
        .sheet(item: $changesFor) { s in SessionChangesView(folder: s.folder, cwd: s.cwd, send: sender(s)) }
        .sheet(item: $logFor) { s in
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Handed to \(Demo.mask(s.folder))", "An \(Demo.mask(s.folder)) übergeben")).font(.headline)
                if let e = logError {
                    Text(e).foregroundStyle(.secondary)
                } else if let lines = logLines {
                    if lines.isEmpty {
                        Text(L("Nothing handed over yet.", "Noch nichts übergeben.")).foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                                    Text(l).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }.frame(maxHeight: 300)
                    }
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
                }
                Text(L("Newest first, the last 20. Only shown; nothing is sent.", "Neueste zuerst, die letzten 20. Nur angezeigt; nichts wird gesendet."))
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    if let l = logLines, !l.isEmpty {
                        Button(L("Copy", "Kopieren")) { Pasteboard.copy(SessionControlText.handedCopy(folder: s.folder, lines: l)) }
                            .help(L("Copy these lines (secrets already masked)", "Diese Zeilen kopieren (Geheimnisse schon maskiert)"))
                    }
                    Spacer()
                    Button(L("Done", "Fertig")) { logFor = nil }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(16).frame(width: 520)
            .task {
                switch await store.log(s) {
                case .success(let l): logLines = SessionControlText.deliveredLines(l)
                case .failure(let e): logError = LogTools.maskSecrets(e.localizedDescription)
                }
            }
        }
        .onAppear { store.window("sessions", open: true) }
        .onDisappear { store.window("sessions", open: false) }
        .sheet(isPresented: $composingAll) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Message to all waiting sessions", "Nachricht an alle wartenden Sitzungen")).font(.headline)
                SessionRecipients(live: store.live, unpicked: $unpicked, text: $text)
                TextField(L("Message", "Nachricht"), text: $text, axis: .vertical).lineLimit(3...8).textFieldStyle(.roundedBorder)
                if let n = SessionControlText.lengthNote(text) {
                    Text(n).font(.caption.monospacedDigit())
                        .foregroundStyle(SessionControlText.canSend(text) ? Color.secondary : Color.red)
                }
                Menu(L("Templates", "Vorlagen")) {
                    ForEach(SessionControlText.allTemplates(custom: customTemplates), id: \.self) { t in Button(t) { text = t } }
                    if let more = SessionControlText.addingTemplate(text, custom: customTemplates) {
                        Divider()
                        Button(L("Remember this text as a template", "Diesen Text als Vorlage merken")) { customTemplates = more }
                    }
                }
                .fixedSize()
                ownTemplates
                if SessionControlText.looksSecret(text) {
                    Label(SessionControlText.secretWarning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
                terminalHint(L("Each reads it only once you type something in its terminal.",
                               "Jede liest sie erst, wenn du in ihrem Terminal etwas eingibst."))
                HStack {
                    Spacer()
                    Button(L("Cancel", "Abbrechen")) {
                        drafts = SessionControlText.keepDraft(text, for: Self.allDraft, in: drafts); composingAll = false
                    }.keyboardShortcut(.cancelAction)
                    Button(L("Queue …", "Vormerken …")) {
                        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        composingAll = false
                        let targets = SessionControlText.pickedTargets(store.live, without: unpicked)
                        drafts = SessionControlText.keepDraft("", for: Self.allDraft, in: drafts)
                        if !t.isEmpty { Task { if !(await store.sendAll(targets, text: t)) { drafts = SessionControlText.restoreDraft(t, for: Self.allDraft, in: drafts) } } }
                    }.keyboardShortcut(.return, modifiers: .command).help(L("Queue (⌘↩)", "Vormerken (⌘↩)")).disabled(!SessionControlText.canSend(text) || SessionControlText.pickedTargets(store.live, without: unpicked).isEmpty)
                }
            }.padding(16).frame(width: 420)
        }
        .sheet(item: $composing) { s in
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Message to \(Demo.mask(s.folder))", "Nachricht an \(Demo.mask(s.folder))")).font(.headline)
                if let c = SessionControlText.sheetContext(store.live.first(where: { $0.session == s.session }) ?? s) {
                    Text(c).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                TextField(L("Message", "Nachricht"), text: $text, axis: .vertical).lineLimit(3...8).textFieldStyle(.roundedBorder)
                if let n = SessionControlText.lengthNote(text) {
                    Text(n).font(.caption.monospacedDigit())
                        .foregroundStyle(SessionControlText.canSend(text) ? Color.secondary : Color.red)
                }
                Menu(L("Templates", "Vorlagen")) {
                    ForEach(SessionControlText.allTemplates(custom: customTemplates), id: \.self) { t in Button(t) { text = t } }
                    if let more = SessionControlText.addingTemplate(text, custom: customTemplates) {
                        Divider()
                        Button(L("Remember this text as a template", "Diesen Text als Vorlage merken")) { customTemplates = more }
                    }
                }
                .fixedSize()
                ownTemplates
                .help(L("Puts a ready text into the field; it is sent only with Send", "Setzt einen fertigen Text ins Feld; gesendet wird erst mit Senden"))
                if let q = SessionControlText.commandQuestion(s), q != text {
                    Button(L("Ask about the command", "Nach dem Befehl fragen")) { text = q }
                        .controlSize(.small)
                        .help(L("Puts a question about the running command into the field (secrets masked); it is sent only with Send",
                                "Setzt eine Frage zum laufenden Befehl ins Feld (Geheimnisse maskiert); gesendet wird erst mit Senden"))
                }
                if let again = SessionControlText.againText(last: store.lastSent[s.session]?.text, current: text) {
                    Button(L("Use the last message", "Letzte Nachricht übernehmen")) { text = again }
                        .controlSize(.small)
                        .help(L("Puts the message last sent to this session into the field; it is sent only with Send",
                                "Setzt die zuletzt an diese Sitzung gesendete Nachricht ins Feld; gesendet wird erst mit Senden"))
                }
                if let r = recent, !r.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Already handed over", "Schon übergeben")).font(.caption.weight(.semibold))
                        ForEach(Array(r.enumerated()), id: \.offset) { _, l in
                            Text(l).font(.system(.caption2, design: .monospaced)).lineLimit(1).truncationMode(.tail)
                        }
                    }
                    .foregroundStyle(.secondary)
                }
                if SessionControlText.looksSecret(text) {
                    HStack(alignment: .top) {
                        Label(SessionControlText.secretWarning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                        Button(L("Mask it", "Maskieren")) { text = LogTools.maskSecrets(text) }.controlSize(.small)
                    }
                }
                let waiting = (store.live.first(where: { $0.session == s.session }) ?? s).state == "waiting"
                if waiting { terminalHint(SessionControlText.waitingNote) }
                HStack {
                    Spacer()
                    Button(L("Cancel", "Abbrechen")) {
                        drafts = SessionControlText.keepDraft(text, for: s.session, in: drafts); composing = nil
                    }.keyboardShortcut(.cancelAction)
                    Button(waiting ? L("Queue", "Vormerken") : L("Send", "Senden")) {
                        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if SessionControlText.looksSecret(t) && !confirmSecret() { return }
                        composing = nil
                        drafts = SessionControlText.keepDraft("", for: s.session, in: drafts)
                        // A refused message (too long, no inbox) comes back as the draft, so the text is not lost.
                        if !t.isEmpty { Task { if !(await store.send(s, text: t)) { drafts = SessionControlText.restoreDraft(t, for: s.session, in: drafts) } } }
                    }.keyboardShortcut(.return, modifiers: .command).help(waiting ? L("Queue (⌘↩)", "Vormerken (⌘↩)") : L("Send (⌘↩)", "Senden (⌘↩)")).disabled(!SessionControlText.canSend(text))
                }
            }.padding(16).frame(width: 420)
            .task {
                recent = nil
                if case .success(let l) = await store.log(s) { recent = SessionControlText.recentHanded(l) }
            }
        }
    }

    private var limitsPopover: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Stuck limits", "Grenzen fürs Hängen")).font(.headline)
            if let e = limitsError {
                Text(e).foregroundStyle(.secondary)
            } else if let lines = limitLines {
                ForEach(lines, id: \.self) { Text($0).font(.system(.caption, design: .monospaced)) }
                Text(L("A call whose command contains the word may run this long; any other the default (20 min unless set otherwise).",
                       "Ein Aufruf, dessen Befehl das Wort enthält, darf so lange laufen; jeder andere die Vorgabe (20 min, wenn nicht anders gesetzt)."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(L("Change it in Terminal: deploys control limit <word> <minutes>", "Ändern im Terminal: deploys control limit <Wort> <Minuten>"))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            } else {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
            }
        }
        .padding(12).frame(width: 340)
        .task {
            switch await store.limits() {
            case .success(let l): limitLines = SessionControlText.limitLines(l)
            case .failure(let e): limitsError = LogTools.maskSecrets(e.localizedDescription)
            }
        }
    }

    /// Asks once more before a message that looks like a key is sent (IDEEN-19 5).
    /// Where the person keeps their own templates (IDEEN-23 1): one per line, shown in the Templates menu.
    private var ownTemplates: some View {
        DisclosureGroup(L("Own templates", "Eigene Vorlagen")) {
            TextEditor(text: $customTemplates).font(.caption).frame(height: 60)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
            Text(L("One per line, at most ten; only on this Mac. Lines that look like a key are left out.",
                   "Eine je Zeile, höchstens zehn; nur auf diesem Mac. Zeilen, die wie ein Schlüssel aussehen, fehlen."))
                .font(.caption2).foregroundStyle(.secondary)
        }
        .font(.caption)
    }

    private func confirmSecret() -> Bool { SessionControlStore.confirmSecret() }

    /// For waiting sessions: queueing is no delivery, so the text is also offered for pasting into the terminal.
    private func terminalHint(_ note: String) -> some View {
        HStack(alignment: .top) {
            Label(note, systemImage: "hourglass").font(.caption).foregroundStyle(.blue)
            Button(L("Copy text", "Text kopieren")) { Pasteboard.copy(text) }.controlSize(.small).disabled(text.isEmpty)
                .help(L("To paste it into the session's terminal yourself", "Um ihn selbst ins Terminal der Sitzung einzufügen"))
        }
    }

    private var historySheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Ended sessions per folder", "Beendete Sitzungen je Ordner")).font(.headline)
                Spacer()
                Picker(L("Time", "Zeitraum"), selection: $historyDays) {
                    Text(L("7 days", "7 Tage")).tag(7)
                    Text(L("30 days", "30 Tage")).tag(30)
                    Text(L("All", "Alles")).tag(0)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if let e = historyError {
                Text(e).foregroundStyle(.secondary)
            } else if let rows = historyRows {
                if rows.isEmpty {
                    Text(L("No ended session in the history yet.", "Noch keine beendete Sitzung im Verlauf.")).foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(rows) { r in
                            HStack(alignment: .firstTextBaseline) {
                                Text(Demo.mask(r.folder)).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 12)
                                Text(SessionControlText.historyText(r)).font(.caption).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            } else {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
            }
            Spacer(minLength: 0)
            if let rows = historyRows, !rows.isEmpty {
                Divider()
                HStack {
                    Text(L("Total", "Summe")).bold()
                    Spacer(minLength: 12)
                    Text(SessionControlText.historyText(SessionControlText.historyTotal(rows))).font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(L("Copy as Markdown", "Als Markdown kopieren")) {
                    Pasteboard.copy(SessionControlText.historyMarkdown(historyRows ?? [], demo: Demo.on))
                }
                .disabled(historyRows?.isEmpty ?? true)
                Spacer()
                Button(L("Close", "Schließen")) { showHistory = false }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20).frame(width: 460, height: 360)
        .task(id: historyDays) {
            historyRows = nil; historyError = nil
            let answer = await store.history(days: historyDays)
            // A load the days picker replaced ends here: its "cancelled" is no error of the new one.
            guard !Task.isCancelled else { return }
            switch answer {
            case .success(let r): historyRows = r; historyError = nil
            case .failure(let e): historyError = LogTools.maskSecrets(e.localizedDescription)
            }
        }
    }

    private func row(_ s: ControlSession) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Button { store.togglePin(s) } label: { Image(systemName: store.pinned.contains(s.session) ? "star.fill" : "star") }
                    .buttonStyle(.borderless).foregroundStyle(store.pinned.contains(s.session) ? Color.yellow : Color.secondary)
                    .help(store.pinned.contains(s.session) ? L("Pinned: stays on top; click to unpin", "Angeheftet: bleibt oben; klicken löst sie")
                                                           : L("Keep this session on top", "Diese Sitzung oben halten"))
                    .accessibilityLabel(store.pinned.contains(s.session) ? L("Unpin", "Lösen") : L("Pin", "Anheften"))
                Text(Demo.mask(s.folder)).font(.headline)
                    .lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    .help(SessionControlText.folderHelp(s, demo: Demo.on))
                if let l = SessionControlText.label(s, labels: store.labels, demo: Demo.on) {
                    Text(l).font(.headline.weight(.regular)).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(SessionControlText.state(s)).font(.caption).foregroundStyle(.secondary)
                    .help(SessionControlText.eventText(s.lastEvent) ?? "")
                if let f = SessionControlText.failedText(s) {
                    Text(f).font(.caption).foregroundStyle(.orange)
                        .help(L("Tool calls of this session that failed", "Fehlgeschlagene Werkzeugaufrufe dieser Sitzung"))
                }
                if let p = store.ports, s.live {
                    SessionPortChips(chips: p.chips(cwd: s.cwd, all: store.live.map(\.cwd)))
                }
                if let o = SessionControlText.origin(s) {
                    Text(o).font(.caption2).padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        .help(L("Where this session runs", "Wo diese Sitzung läuft"))
                }
                if SessionControlText.isNew(s, now: Date()) {
                    Text(L("new", "neu")).font(.caption2.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor))
                        .help(L("Started less than five minutes ago", "Vor weniger als fünf Minuten gestartet"))
                }
                if let r = SessionControlText.runtime(s, now: Date()) {
                    Text(r + (SessionControlText.pace(s, now: Date()).map { " · " + $0 } ?? "")).font(.caption).foregroundStyle(.tertiary)
                        .help(SessionControlText.pidHelp(s) ?? "")
                }
                if let n = SessionControlText.sameFolder(store.live)[s.cwd] {
                    Label(SessionControlText.sameFolderText(n), systemImage: "square.on.square").font(.caption).foregroundStyle(.orange)
                        .help(L("Several sessions change the same folder; they can get in each other's way",
                                "Mehrere Sitzungen ändern denselben Ordner; sie können sich in die Quere kommen"))
                }
                if let p = SessionControlText.pendingText(s) {
                    Text(p).font(.caption).foregroundStyle(SessionControlText.pendingStale(s) ? Color.orange : Color.blue)
                        .help(SessionControlText.pendingHelp(s))
                }
                Spacer()
                if let u = SessionControlText.usage(s) {
                    Text(u).font(.caption.monospacedDigit()).foregroundStyle(SessionControlText.heavy(s) ? Color.orange : Color.secondary)
                        .help(SessionControlText.usageHelp(s))
                }
            }
            if let g = store.facts[s.session], g.branch != nil {
                HStack(spacing: 8) {
                    if let b = g.branch {
                        Label(Demo.on ? Demo.mask(b) : SessionGit.branchText(b), systemImage: "arrow.triangle.branch")
                            .lineLimit(1).truncationMode(.middle)
                    }
                    if let w = g.worktree {
                        Text(L("worktree \(Demo.mask(w))", "Worktree \(Demo.mask(w))")).lineLimit(1).truncationMode(.middle)
                    }
                    if let c = SessionGit.changedText(g, demo: Demo.on) { Text(c).foregroundStyle(.orange).lineLimit(1) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            SessionProjectLine(session: s)
            if let b = SessionControlText.bash(s) {
                Text(b + (SessionControlText.limitText(s) ?? "")).font(.system(.caption, design: .monospaced)).lineLimit(2)
                    .foregroundStyle((SessionControlText.limitLevel(s) ?? 0) >= 1 ? Color.orange : Color.primary)
                    .help(L("After the limit the session counts as stuck; deploys control limit changes it per command word",
                            "Nach der Grenze gilt die Sitzung als hängend; deploys control limit ändert sie je Befehlswort"))
                if let f = SessionControlText.limitFraction(s) {
                    ProgressView(value: f).progressViewStyle(.linear).controlSize(.mini).frame(maxWidth: 220)
                        .tint((SessionControlText.limitLevel(s) ?? 0) >= 1 ? Color.orange : Color.accentColor)
                        .accessibilityLabel(L("Way to the stuck limit", "Weg bis zur Hänge-Grenze"))
                }
            }
            else if let l = SessionControlText.lastStep(s) { Text(l).font(.caption).foregroundStyle(.secondary) }
            if !s.calls.isEmpty {
                DisclosureGroup(SessionControlText.callsTitle(s.calls.count)) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(SessionControlText.callLines(s).enumerated()), id: \.offset) { _, line in
                            Text(line).font(.system(.caption, design: .monospaced)).lineLimit(2).textSelection(.enabled)
                        }
                    }
                }
                .font(.caption)
            }
            if s.stuck, let r = s.reason { Text(SessionControlText.reasonText(r)).font(.caption).foregroundStyle(.orange) }
            if let sent = store.lastSent[s.session] {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    Text(SessionControlText.sentLine(sent.text, at: sent.at, now: ctx.date, pending: s.pending,
                                                     toolsAtSend: store.sentTools[s.session], tools: s.tools))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                // Right-click: the whole text that was sent (IDEEN-32 7), secrets masked.
                .contextMenu {
                    if let c = SessionControlText.sentCopy(sent.text) {
                        Button(L("Copy the sent text", "Gesendeten Text kopieren")) { Pasteboard.copy(c) }
                    }
                }
            }
            SessionContextLine(session: s)
            if drafts[s.session] != nil {
                Label(L("An unsent draft waits in Message …", "Ein ungesendeter Entwurf liegt in Nachricht …"), systemImage: "pencil")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let a = SessionControlText.askingHint(s) {
                Label(a, systemImage: "questionmark.bubble").font(.caption).foregroundStyle(.purple)
                    .help(L("A permission question is open. Answer it in the session's terminal; Deploy Center never answers it.",
                            "Eine Berechtigungsfrage ist offen. Beantworte sie im Terminal der Sitzung; Deploy Center beantwortet sie nie."))
            } else if let w = SessionControlText.waitingHint(s) {
                Label(w, systemImage: "hourglass").font(.caption).foregroundStyle(.blue)
                    .help(L("The session finished its step and waits for a message from you", "Die Sitzung hat ihren Schritt beendet und wartet auf eine Nachricht von dir"))
            }
            HStack {
                Button(L("Message …", "Nachricht …")) { text = drafts[s.session] ?? ""; composing = s }
                Button(L("Status?", "Stand?")) { Task { await store.send(s, text: SessionControlText.statusQuestion) } }
                    .disabled(!SessionControlText.canAskStatus(s, sending: store.sending))
                    .help(L("Sends “\(SessionControlText.statusQuestion)” with one click", "Schickt mit einem Klick „\(SessionControlText.statusQuestion)“"))
                Button(L("Ask to stop …", "Stoppen lassen …")) { Task { await store.stop(s) } }
                if !Demo.on {
                    Button(L("Name …", "Name …")) { labelText = store.labels[s.session] ?? ""; labelFor = s }
                        .help(L("Your own name for this session, kept on this Mac only", "Dein eigener Name für diese Sitzung, nur auf diesem Mac"))
                }
                if !Demo.on && store.facts[s.session]?.branch != nil {
                    Button(L("Changes …", "Änderungen …")) { changesFor = s }
                        .help(L("The changed files of this session's folder and their diff; only shown", "Die geänderten Dateien im Ordner dieser Sitzung und ihr Diff; nur Anzeige"))
                }
                Button(L("Handed over", "Übergeben")) { logLines = nil; logError = nil; logFor = s }
                    .help(L("What Deploy Center handed this session, newest first", "Was Deploy Center dieser Sitzung übergeben hat, neueste zuerst"))
                if s.pending {
                    Button(L("Withdraw …", "Zurückziehen …")) { Task { await store.unsend(s.session, folder: s.folder) } }
                        .help(L("Take back the messages this session has not read yet", "Die Nachrichten zurücknehmen, die diese Sitzung noch nicht gelesen hat"))
                }
                if !SessionControlText.abortCalls(s).isEmpty { Button(L("End command …", "Befehl beenden …")) { Task { await store.abort(s) } } }
                Spacer()
                if let u = SessionControlText.folderURL(s) {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([u]) } label: { Image(systemName: "folder") }
                        .help(L("Show the session's folder in the Finder; right-click to copy its path",
                                "Den Ordner der Sitzung im Finder zeigen; Rechtsklick kopiert den Pfad"))
                        .contextMenu {
                            // Opens a new Terminal window in the folder (IDEEN-28 4); nothing runs in the session.
                            Button(L("Open in Terminal", "Im Terminal öffnen")) {
                                if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SessionControlText.terminalApp) {
                                    NSWorkspace.shared.open([u], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                                }
                            }
                            if let p = SessionControlText.copyablePath(s, demo: Demo.on) {
                                Button(L("Copy the path", "Pfad kopieren")) { Pasteboard.copy(p) }
                            }
                        }
                        .accessibilityLabel(L("Show in Finder", "Im Finder zeigen"))
                }
                if let t = SessionControlText.transcriptURL(s) {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([t]) } label: { Image(systemName: "doc.text") }
                        .help(L("Show the session's transcript file in the Finder; right-click to copy its path",
                                "Die Verlaufsdatei der Sitzung im Finder zeigen; Rechtsklick kopiert den Pfad"))
                        .contextMenu {
                            if let p = SessionControlText.copyableTranscript(s, demo: Demo.on) {
                                Button(L("Copy the path", "Pfad kopieren")) { Pasteboard.copy(p) }
                            }
                        }
                        .accessibilityLabel(L("Show the transcript in Finder", "Verlauf im Finder zeigen"))
                }
                Button { Pasteboard.copy(SessionControlText.rowText(s)) } label: { Image(systemName: "doc.on.doc") }
                    .help(L("Copy this row as text for a chat (secrets masked)", "Diese Zeile als Text für einen Chat kopieren (Geheimnisse maskiert)"))
                    .accessibilityLabel(L("Copy the row", "Zeile kopieren"))
                if let c = SessionControlText.copyableCommand(s) {
                    Button { Pasteboard.copy(c) } label: { Image(systemName: "terminal") }
                        .help(L("Copy the running command (secrets masked)", "Den laufenden Befehl kopieren (Geheimnisse maskiert)"))
                        .accessibilityLabel(L("Copy the command", "Befehl kopieren"))
                }
                Button { store.toggleMute(s) } label: { Image(systemName: store.muted.contains(s.session) ? "bell.slash.fill" : "bell") }
                    .help(store.muted.contains(s.session) ? L("Notifications of this session are off until it ends; click to turn them on",
                                                              "Mitteilungen dieser Sitzung sind aus, bis sie endet; klicken schaltet sie ein")
                                                          : L("Turn off the notifications of this session until it ends", "Mitteilungen dieser Sitzung ausschalten, bis sie endet"))
                    .accessibilityLabel(store.muted.contains(s.session) ? L("Unmute", "Stummschaltung aufheben") : L("Mute", "Stumm schalten"))
                Button { Pasteboard.copy(s.session) } label: { Image(systemName: "number") }
                    .help(L("Copy the session ID (for claude --resume); right-click for the whole command",
                            "Sitzungs-ID kopieren (für claude --resume); Rechtsklick für den ganzen Befehl"))
                    .contextMenu {
                        if let c = SessionControlText.resumeCommand(s) {
                            Button(L("Copy the command to resume it", "Befehl zum Fortsetzen kopieren")) { Pasteboard.copy(c) }
                        }
                    }
                    .accessibilityLabel(L("Copy the session ID", "Sitzungs-ID kopieren"))
            }.controlSize(.small)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(s.stuck ? Color.orange.opacity(0.12) : Color.secondary.opacity(0.08)))
    }
}
