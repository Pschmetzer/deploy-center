// Deploy Center — the speed mode (`deploys speed`, lib/x-speed.sh): parallel PR merges in rounds without a pause, then
// deploy and autofix. Off by default. The main window's header has its switch with the throughput (merges per minute,
// deploys, load) and why it is on; Settings > Deploy & guard has its options. The app only calls the script.

import SwiftUI
import AppKit

/// `deploys speed status --json`. Every field is optional, so an older or newer script still decodes.
struct SpeedStatus: Decodable, Equatable {
    struct Auto: Decodable, Equatable { let enabled: Bool?; let threshold: Int? }
    struct Load: Decodable, Equatable { let avg: Double?; let cpus: Int?; let percent: Int? }
    struct Round: Decodable, Equatable { let at: Double?; let seconds: Int?; let merged: Int?; let resolved: Int?; let failed: Int? }
    let on: Bool?
    let auto: Auto?
    let deploy: Bool?
    let autofix: Bool?
    let workers: Int?
    let active: Bool?
    let reason: String?
    let backlog: Int?
    let brake: String?
    let load: Load?
    let mergesPerMinute: Double?
    let mergedLastHour: Int?
    let deploysLastHour: Int?
    let deploying: Bool?
    let lastRound: Round?
    /// "hung" when the last round was aborted for taking too long; `warning` is set while GitHub cannot be read (backoff).
    var outcome: String? = nil
    struct Warning: Decodable, Equatable { let kind: String?; let since: Double?; let tries: Int? }
    var warning: Warning? = nil
    /// `speed focus` (lib/speedfocus.sh): Claude closed until the backlog is worked off.
    struct Focus: Decodable, Equatable {
        struct Last: Decodable, Equatable { let at: Double?; let reason: String?; let reopened: [String]? }
        let active: Bool?; let phase: String?; let since: Double?; let waitingFor: Int?
        let closed: [String]?; let endedSessions: Int?; let last: Last?
    }
    var focus: Focus? = nil
    /// The load guard (lib/loadguard.sh): steps back while `deploys perf` says RED (newer scripts).
    struct LoadGuard: Decodable, Equatable { let on: Bool?; let throttled: Bool?; let since: Double?; let level: String?; let reasons: [String]? }
    var loadGuard: LoadGuard? = nil
    /// Up to this many workers per repo for its conflicts (`speed set shards`); 1 = one worker per repo.
    var shards: Int? = nil
    /// These repos first, in this order (`speed set priority`); older scripts send none.
    var priority: [String]? = nil
    /// A normal pass of `deploys prs` that holds the lock, so the speed job waits (`speed kick` ends it).
    struct Blocked: Decodable, Equatable { let by: String?; let pid: Int?; let since: Double? }
    var blocked: Blocked? = nil
    /// What the running round does right now (`speed_now_json`): per job the pull request and step, and background clones.
    struct Now: Decodable, Equatable {
        struct Job: Decodable, Equatable, Identifiable {
            let repo: String; let shard: String?; let started: Bool?; let pr: Int?; let since: Double?; let step: String?; let stepAt: Double?
            var id: String { repo + "@" + (shard ?? "") }
        }
        struct Clone: Decodable, Equatable, Identifiable { let repo: String; let since: Double?; var id: String { repo } }
        let at: Double?; let jobs: [Job]?; let clones: [Clone]?
    }
    var now: Now? = nil
}

/// Pure: the short line next to the switch, e.g. "1.4 merges/min · 3 deploys/h · load 62 %".
enum SpeedText {
    /// Whether a switch asks first: the speed mode or its auto mode going on, and "deploy after each round", which puts
    /// every later round into production.
    static func asks(_ args: [String], autoOn: Bool) -> Bool {
        args == ["on"] || args == ["set", "deploy", "on"] || (!autoOn && args.starts(with: ["auto", "on"]))
    }

    static func line(_ s: SpeedStatus) -> String {
        var parts: [String] = []
        let m = s.mergesPerMinute ?? 0
        let per = DiskText.number(m)
        parts.append(L("\(per) merges/min", "\(per) Merges/Min."))
        if s.deploying == true { parts.append(L("deploying", "deployt")) }
        else { parts.append(L("\(s.deploysLastHour ?? 0) deploys/h", "\(s.deploysLastHour ?? 0) Deploys/Std.")) }
        if let p = s.load?.percent { parts.append(L("load \(p) %", "Last \(p) %")) }
        return parts.joined(separator: " · ")
    }

    /// One plain verdict on what the speed mode does right now: (icon, text, orange = not at full speed).
    static func verdict(_ s: SpeedStatus, now t: Double = Date().timeIntervalSince1970) -> (String, String, Bool) {
        let busy = (s.now?.jobs ?? []).filter { $0.pr != nil }
        if s.warning?.kind == "github" {
            let n = s.warning?.tries ?? 1
            return ("exclamationmark.triangle.fill", L("GitHub not reachable (try \(n)), waiting before the next round", "GitHub nicht erreichbar (Versuch \(n)), Pause vor der nächsten Runde"), true)
        }
        if s.outcome == "hung" {
            return ("exclamationmark.triangle.fill", L("Round hung, aborted", "Runde hing, abgebrochen"), true)
        }
        var load = ""
        if let p = s.load?.percent { load = " (\(L("load", "Last")) \(p) %)" }
        if s.loadGuard?.throttled == true {
            return ("tortoise.fill",
                    busy.isEmpty ? L("Slowed down: the Mac is overloaded\(load), almost nothing runs", "Gebremst: Mac überlastet\(load), es läuft kaum etwas")
                                 : L("Slowed down: the Mac is overloaded\(load), \(busy.count) pull request(s) in progress", "Gebremst: Mac überlastet\(load), \(busy.count) PR in Arbeit"), true)
        }
        if busy.contains(where: { SpeedNow.stuck($0, t) }) {
            return ("exclamationmark.triangle.fill", L("Working, but a step looks stuck", "Arbeitet, aber ein Schritt hängt vermutlich"), true)
        }
        if !busy.isEmpty { return ("gearshape.2.fill", L("Working: \(busy.count) pull request(s) in progress", "Arbeitet: \(busy.count) PR in Bearbeitung"), false) }
        if (s.backlog ?? 0) == 0 { return ("checkmark.circle.fill", L("Nothing to do, queue is empty", "Nichts zu tun, Warteschlange leer"), false) }
        if let b = s.brake { return ("pause.circle.fill", L("Waiting: \(b)", "Wartet: \(b)"), true) }
        return ("hourglass", L("Between rounds, \(s.backlog ?? 0) waiting", "Zwischen zwei Runden, \(s.backlog ?? 0) warten"), false)
    }

    /// The capsule: what waits and what got through, in words.
    static func badge(_ s: SpeedStatus) -> String {
        let base = L("\(s.backlog ?? 0) open · \(s.mergedLastHour ?? 0) merged/h", "\(s.backlog ?? 0) offen · \(s.mergedLastHour ?? 0) gemergt/Std.")
        // How many hang on a conflict or an error: the failed ones of the last round (IDEEN-NACHTRAG 36).
        guard let f = s.lastRound?.failed, f > 0 else { return base }
        return base + L(" · \(f) stuck", " · \(f) hängen")
    }

    /// With pull requests waiting and none merged for an hour: the likely cause, from what the status reports. Else nil.
    static func stall(_ s: SpeedStatus) -> String? {
        guard s.active == true, (s.mergedLastHour ?? 0) == 0, (s.backlog ?? 0) > 0 else { return nil }
        let head = L("Nothing merged in the last hour: ", "In der letzten Stunde nichts gemergt: ")
        if let b = s.brake { return head + b }
        if s.blocked != nil { return head + L("a normal pull request pass holds the lock", "ein normaler PR-Durchlauf hält die Sperre") }
        if let c = s.now?.clones?.first { return head + L("the local copy of \(c.repo) is still being made", "die lokale Kopie von \(c.repo) entsteht noch") }
        if let j = s.now?.jobs?.first(where: { $0.pr != nil }), let pr = j.pr {
            return head + L("still working on \(j.repo)#\(pr)", "arbeitet noch an \(j.repo)#\(pr)")
        }
        if let f = s.lastRound?.failed, f > 0 { return head + L("\(f) failed in the last round", "\(f) in der letzten Runde fehlgeschlagen") }
        return head + L("no cause reported; see the live view", "keine Ursache gemeldet; siehe Live-Ansicht")
    }

    /// From here on a rate counts as slow (IDEEN-NACHTRAG 38).
    static let slowBelow = 3

    /// Work waits, the mode runs, and fewer than `slowBelow` pull requests got through in the hour (but not none: that is `stall`).
    static func slow(_ s: SpeedStatus) -> String? {
        guard s.active == true, let m = s.mergedLastHour, m > 0, m < slowBelow, (s.backlog ?? 0) >= slowBelow else { return nil }
        return L("Only \(m) merged in the last hour with \(s.backlog ?? 0) waiting: slower than \(slowBelow) an hour.",
                 "Nur \(m) in der letzten Stunde gemergt, \(s.backlog ?? 0) warten: langsamer als \(slowBelow) pro Stunde.")
    }

    /// The menu's line while it does not run.
    static func menuLine(_ s: SpeedStatus) -> String {
        L("Speed: \(s.backlog ?? 0) open, \(s.mergedLastHour ?? 0) merged in the last hour",
          "Speed: \(s.backlog ?? 0) offen, \(s.mergedLastHour ?? 0) in der letzten Stunde gemergt")
    }

    /// Why it is on (or waits), for the tooltip.
    static func why(_ s: SpeedStatus) -> String {
        var out = s.reason ?? ""
        if let b = s.backlog { out += L("\n\(b) pull requests to work on", "\n\(b) Pull Requests zu bearbeiten") }
        if let b = s.brake { out += L("\nWaiting: \(b)", "\nWartet: \(b)") }
        if s.loadGuard?.throttled == true {
            let r = (s.loadGuard?.reasons ?? []).joined(separator: "; ")
            out += L("\nStepped back, the Mac is overloaded: \(r)", "\nZurückgeschaltet, der Mac ist überlastet: \(r)")
        }
        if s.focus?.active == true { out += "\n" + focus(s) }
        return out
    }

    /// The focus line: what is closed and when it starts again.
    static func focus(_ s: SpeedStatus) -> String {
        guard let f = s.focus else { return "" }
        if f.active == true {
            switch f.phase {
            case "closed":
                let what = (f.closed ?? []).joined(separator: ", ")
                let n = f.endedSessions ?? 0
                return L("Mac cleared: \(what.isEmpty ? "Claude Code sessions" : what) closed (\(n) \(n == 1 ? "session" : "sessions")). Starts again when the backlog is worked off.",
                         "Mac freigeräumt: \(what.isEmpty ? "Claude-Code-Sitzungen" : what) geschlossen (\(n) \(n == 1 ? "Sitzung" : "Sitzungen")). Startet wieder, sobald der Rückstau abgearbeitet ist.")
            case "closing":
                if let w = f.waitingFor { return L("Clearing the Mac: waiting for \(w) busy sessions to finish their turn …", "Mac wird freigeräumt: warte auf \(w) laufende Sessions …") }
                return L("Clearing the Mac: closing Claude …", "Mac wird freigeräumt: Claude wird geschlossen …")
            default:
                return L("Clearing the Mac: the speed job closes Claude shortly.", "Mac wird freigeräumt: der Speed-Job schließt Claude gleich.")
            }
        }
        if let l = f.last, let r = l.reason {
            let o = (l.reopened ?? []).joined(separator: ", ")
            return L("Last clearing ended: \(r); started again: \(o.isEmpty ? "nothing" : o).", "Letztes Freiräumen beendet: \(r); wieder gestartet: \(o.isEmpty ? "nichts" : o).")
        }
        return ""
    }
}

@MainActor final class SpeedWatch: ObservableObject {
    static let shared = SpeedWatch()
    @Published private(set) var status: SpeedStatus?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    /// Why the last `speed status` could not be read; nil after a good answer.
    @Published private(set) var readError: String?
    /// Set when a start was pressed (start now, switch on) and cleared once the status says it runs or after 90 s,
    /// so the window shows "starting …" instead of an unchanged header while the job comes up.
    @Published private(set) var startingSince: Date?
    var starting: Bool { startingSince.map { Date().timeIntervalSince($0) < 90 } ?? false }
    private var timer: Timer?
    private var inFlight = false
    private var ticks = 0

    /// Every 30 seconds while the app runs; the script answers from two small files, no network.
    func start() {
        guard timer == nil else { return }
        Task { await refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in
                guard !PollPace.screensAsleep else { return }
                // Speed mode off: every 2 minutes is enough (each look starts the script).
                let w = SpeedWatch.shared
                w.ticks += 1
                guard w.status?.on == true || w.starting || w.ticks % 4 == 0 else { return }
                await SpeedWatch.shared.refresh()
            }
        }
        timer?.tolerance = 3
    }

    private var again = false
    func refresh() async {
        // A refresh asked for while one runs is not dropped: it runs again once that one ends, so a button press
        // (start, switch) never leaves the header on the status read before it.
        guard !inFlight else { again = true; return }
        inFlight = true; defer { inFlight = false }
        repeat {
            again = false
            do {
                let s = try await Tool.json(["speed", "status", "--json"], as: SpeedStatus.self, timeout: 20)
                // Only on a change: every assignment redraws the windows that watch.
                if status != s { status = s }
                if readError != nil { readError = nil }
                if s.active == true || s.on != true || !starting { startingSince = nil }
            } catch { readError = LogTools.maskSecrets((error as? ToolError)?.message ?? error.localizedDescription) }
        } while again
    }

    /// Turning it (or its auto mode or deploying) on deploys and merges without asking from then on: the owner check
    /// and a question.
    private func confirmed(_ args: [String]) async -> Bool {
        guard SpeedText.asks(args, autoOn: status?.auto?.enabled == true) else { return true }
        let deploy = args.first == "set"
        guard await OwnerCheck.confirm(deploy ? L("let the speed mode deploy to production", "den Speed-Modus in Produktion deployen lassen")
                                              : L("switch on the speed mode", "den Speed-Modus einschalten")) else { return false }
        let a = NSAlert()
        if deploy {
            a.messageText = L("Deploy to production after each round?", "Nach jeder Runde in Produktion deployen?")
            a.informativeText = L("From then on, every speed mode round that merged something deploys everything changed to production, without asking again.",
                                  "Ab dann deployt jede Speed-Modus-Runde, die etwas gemergt hat, alles Geänderte in Produktion, ohne noch einmal zu fragen.")
        } else {
            a.messageText = args == ["on"] ? L("Switch on the speed mode?", "Speed-Modus einschalten?")
                                           : L("Switch the speed mode on by itself at a backlog?", "Speed-Modus bei Rückstau selbst einschalten?")
            a.informativeText = L("Pull requests are merged in parallel rounds without a pause, as deploys prs allows (autoMerge, autoResolve), with no caps. ",
                                  "Pull Requests werden in parallelen Runden ohne Pause gemergt, so weit deploys prs es erlaubt (autoMerge, autoResolve), ohne Grenzen. ")
                + ((status?.deploy ?? true) ? L("After each round everything changed is deployed to production. ", "Nach jeder Runde wird alles Geänderte in Produktion deployt. ") : "")
                + ((status?.autofix ?? true) ? L("Failed builds go to autofix without caps.", "Kaputte Builds gehen ohne Grenzen an Autofix.") : "")
        }
        // The safe answer is the default (Return): switching on is the second button.
        a.addButton(withTitle: L("Cancel", "Abbrechen")); a.addButton(withTitle: L("Switch on", "Einschalten"))
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertSecondButtonReturn
    }

    /// "Clear the Mac for the speed mode": quits Claude and every Claude Code session until the backlog is worked off.
    func focus(_ on: Bool) async {
        if on {
            guard await OwnerCheck.confirm(L("clear the Mac for the speed mode", "den Mac für den Speed-Modus freiräumen")) else { return }
            let a = NSAlert()
            a.messageText = L("Clear the Mac for the speed mode?", "Mac für den Speed-Modus freiräumen?")
            a.informativeText = L("Deploy Center quits the Claude app and ends every Claude Code session on this Mac, running ones too (busy ones get up to 3 minutes to finish their turn; transcripts and files stay). The speed mode then merges without the load brake. When the backlog is worked off, Claude starts again by itself.",
                                  "Deploy Center beendet die Claude-App und alle Claude-Code-Sitzungen auf diesem Mac, auch laufende (beschäftigte bekommen bis zu 3 Minuten für ihren Zug; Verläufe und Dateien bleiben). Der Speed-Modus mergt dann ohne Lastbremse. Ist der Rückstau abgearbeitet, startet Claude von selbst wieder.")
                + ((status?.deploy ?? true) ? L(" After each round everything changed is deployed to production.", " Nach jeder Runde wird alles Geänderte in Produktion deployt.") : "")
            // The safe answer is the default (Return): quitting every session is the second button.
            a.addButton(withTitle: L("Cancel", "Abbrechen")); a.addButton(withTitle: L("Clear the Mac", "Freiräumen")).hasDestructiveAction = true
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertSecondButtonReturn else { return }
        }
        busy = true; defer { busy = false }
        do {
            let out = try await Tool.run(["speed", "focus"] + (on ? ["on", "--yes"] : ["off"]), timeout: 60)
            message = String(decoding: out, as: UTF8.self).split(separator: "\n").first.map(String.init)
        } catch { message = (error as? ToolError)?.message ?? error.localizedDescription }
        await refresh()
    }

    func run(_ args: [String]) async {
        guard await confirmed(args) else { return }
        busy = true; defer { busy = false }
        if args == ["kick"] || args == ["on"] { startingSince = Date() }
        do {
            let out = try await Tool.run(["speed"] + args, timeout: 60)
            message = String(decoding: out, as: UTF8.self).split(separator: "\n").first.map(String.init)
        } catch {
            message = (error as? ToolError)?.message ?? error.localizedDescription
            // Nothing is starting then: no spinner for 90 s with the button hidden.
            if args == ["kick"] || args == ["on"] { startingSince = nil }
        }
        await refresh()
        // The job needs a moment to take the lock after a start; read the status once more so the header follows.
        if args == ["kick"] || args == ["on"] { try? await Task.sleep(for: .seconds(4)); await refresh() }
    }
}

/// The switch in the main window's header: a bolt, orange while active, with the throughput next to it.
struct SpeedBadge: View {
    @ObservedObject var watch = SpeedWatch.shared
    @Environment(\.openWindow) private var openWindow

    private var tooltip: String {
        if let s = watch.status, s.active == true {
            var out: String = SpeedText.why(s)
            if let c = SpeedText.stall(s) ?? SpeedText.slow(s) { out += "\n" + c }
            return out + L("\nClick: live view", "\nKlick: Live-Ansicht")
        }
        if watch.status == nil && watch.readError != nil {
            return L("Speed status could not be read. Click: live view.", "Speed-Status nicht lesbar. Klick: Live-Ansicht.")
        }
        return L("Speed mode is off. Click: live view with its switch.", "Speed-Modus ist aus. Klick: Live-Ansicht mit Schalter.")
    }

    private var spoken: String {
        guard let s = watch.status else { return L("unknown", "unbekannt") }
        guard s.active == true else { return L("off", "aus") }
        return SpeedText.badge(s) + " · " + SpeedText.line(s) + (SpeedText.stall(s).map { " · " + $0 } ?? "")
    }

    var body: some View {
        let s = watch.status
        let active = s?.active == true
        // Running, but nothing merged for an hour with work waiting: yellow, the cause is in the tooltip.
        let stalled = s.map { SpeedText.stall($0) != nil || SpeedText.slow($0) != nil } ?? false
        // A click opens the live window (SpeedLive.swift); the switch is in there, so a click never turns it off by accident.
        Button {
            openWindow(id: "speed")
        } label: {
            HStack(spacing: 4) {
                Image(systemName: stalled ? "exclamationmark.triangle.fill" : active ? "bolt.fill" : "bolt").accessibilityHidden(true)
                if s?.focus?.active == true { Image(systemName: "moon.zzz.fill").accessibilityHidden(true) }
                Text(L("Speed", "Speed")).font(.caption.weight(.semibold))
                if active, let s { Text(SpeedText.badge(s)).font(.caption.monospacedDigit()) }
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 2)
            // Dark on orange and yellow: white on system orange has about 2:1.
            .foregroundStyle(stalled || active ? Color.black : Color.secondary)
            .background(Capsule().fill(stalled ? Color.yellow : active ? Color.orange : Color.clear))
            .overlay(Capsule().stroke(active ? Color.clear : Color.secondary.opacity(0.4)))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .layoutPriority(2)
        .help(tooltip)
        .accessibilityLabel(L("Speed mode", "Speed-Modus"))
        .accessibilityValue(spoken)
        .task { watch.start() }
    }
}

extension SpeedStatus {
    static let off = SpeedStatus(on: false, auto: nil, deploy: nil, autofix: nil, workers: nil, active: false, reason: nil, backlog: nil,
                                 brake: nil, load: nil, mergesPerMinute: nil, mergedLastHour: nil, deploysLastHour: nil, deploying: nil, lastRound: nil)
}

struct SpeedMenuSection: View {
    @ObservedObject var watch = SpeedWatch.shared
    var body: some View {
        if let s = watch.status, s.active == true {
            Text(L("Speed mode: ", "Speed-Modus: ") + SpeedText.line(s))
            Button(L("Speed mode off", "Speed-Modus aus")) { Task { await watch.run(["off"]) } }.disabled(watch.busy || s.on != true)
        } else if let s = watch.status {
            Text(SpeedText.menuLine(s))
            // On asks first (owner check and question), as everywhere.
            if s.on != true { Button(L("Speed mode on …", "Speed-Modus an …")) { Task { await watch.run(["on"]) } }.disabled(watch.busy) }
            else { Button(L("Speed mode off", "Speed-Modus aus")) { Task { await watch.run(["off"]) } }.disabled(watch.busy) }
        }
        if watch.status?.focus?.active == true {
            Text(SpeedText.focus(watch.status ?? .off))
            Button(L("Start Claude again now", "Claude jetzt wieder starten")) { Task { await watch.focus(false) } }.disabled(watch.busy)
        } else if watch.status != nil {
            Button(L("Clear the Mac for the speed mode …", "Mac freiräumen für Speed-Modus …")) { Task { await watch.focus(true) } }.disabled(watch.busy)
        }
    }
}

struct SpeedSettings: View {
    @ObservedObject var watch = SpeedWatch.shared

    var body: some View {
        let s = watch.status
        Section {
            Text(L("Off by default. For a backlog of pull requests: merged in parallel rounds without a pause (one worker per CPU core, a lock per repo), then everything changed goes live and failed builds go to autofix. It waits only while memory or swap is tight; CPU load never stops it.",
                   "Standardmäßig aus. Für einen Rückstau an Pull Requests: in parallelen Runden ohne Pause gemergt (ein Worker pro CPU-Kern, eine Sperre pro Repo), danach geht alles Geänderte live und kaputte Builds gehen an Autofix. Er wartet nur, solange RAM oder Swap knapp sind; CPU-Last hält ihn nie an."))
                .font(.caption).foregroundStyle(.secondary)
            if let e = watch.readError {
                HStack {
                    Text((s == nil ? L("Status unknown, the switches below do not show it: ", "Status unbekannt, die Schalter unten zeigen ihn nicht: ")
                                   : L("Could not read the status; shown is the last one: ", "Status nicht lesbar; gezeigt ist der letzte: ")) + e)
                        .font(.caption).foregroundStyle(Color.dangerText).textSelection(.enabled)
                    Button(L("Try again", "Erneut versuchen")) { Task { await watch.refresh() } }
                }
            }
            Toggle(L("Speed mode", "Speed-Modus"), isOn: Binding(get: { s?.on ?? false }, set: { on in Task { await watch.run([on ? "on" : "off"]) } }))
            Toggle(L("Switch on by itself at a backlog", "Bei Rückstau selbst einschalten"), isOn: Binding(
                get: { s?.auto?.enabled ?? false },
                set: { on in Task { await watch.run(on ? ["auto", "on"] : ["auto", "off"]) } }))
                .help(L("On at that many pull requests to merge or bring up to date, off again below half of it.",
                        "An ab so vielen Pull Requests zum Mergen oder Aktualisieren, wieder aus unter der Hälfte davon."))
            CapRow(title: L("Backlog threshold (pull requests)", "Rückstau-Schwelle (Pull Requests)"), value: s?.auto?.threshold, busy: watch.busy) { n in
                Task { await watch.run(["set", "threshold", String(max(n, 1))]) }
            }
            Toggle(L("Deploy after each round", "Nach jeder Runde deployen"), isOn: Binding(
                get: { s?.deploy ?? false }, set: { on in Task { await watch.run(["set", "deploy", on ? "on" : "off"]) } }))
                .help(L("deploy-changed --yes --skip-failed after a round that merged something.",
                        "deploy-changed --yes --skip-failed nach einer Runde, die etwas gemergt hat."))
            Toggle(L("Autofix without caps after each round", "Autofix ohne Grenzen nach jeder Runde"), isOn: Binding(
                get: { s?.autofix ?? true }, set: { on in Task { await watch.run(["set", "autofix", on ? "on" : "off"]) } }))
            CapRow(title: L("Workers (0 = one per CPU core)", "Worker (0 = einer pro CPU-Kern)"), value: s?.workers, busy: watch.busy) { n in
                Task { await watch.run(["set", "workers", String(n)]) }
            }
            CapRow(title: L("Workers per repo for conflicts (1 = off)", "Worker pro Repo für Konflikte (1 = aus)"), value: s?.shards, busy: watch.busy) { n in
                Task { await watch.run(["set", "shards", String(max(n, 1))]) }
            }
            .help(L("A repo with many conflicts is split: each worker resolves its share at the same time. Faster, but a little more Claude use: what was resolved against an older main can conflict again after the next merge.",
                    "Ein Repo mit vielen Konflikten wird aufgeteilt: jeder Worker löst seinen Teil gleichzeitig. Schneller, aber etwas mehr Claude-Verbrauch: was gegen einen älteren Stand gelöst wurde, kann nach dem nächsten Merge erneut kollidieren."))
            SpeedPriorityRow()
            Toggle(L("Step back when the Mac is overloaded", "Bei Überlast zurückschalten"), isOn: Binding(
                get: { s?.loadGuard?.on ?? false }, set: { on in Task { await watch.run(["set", "loadguard", on ? "on" : "off"]) } }))
                .help(L("While Performance says RED or memory gets tight: a quarter of the workers, conflicts go to the Claude routine (Pull requests) or wait, local checks wait. Full power again once the Mac has room.",
                        "Solange Performance ROT meldet oder der Speicher knapp wird: ein Viertel der Worker, Konflikte gehen an die Claude-Routine (Pull Requests) oder warten, lokale Prüfungen warten. Volle Leistung, sobald der Mac wieder Luft hat."))
            if s?.loadGuard?.throttled == true {
                Text(L("Stepped back now: ", "Gerade zurückgeschaltet: ") + (s?.loadGuard?.reasons ?? []).joined(separator: "; "))
                    .font(.caption).foregroundStyle(.orange)
            }
            Toggle(L("Clear the Mac for the speed mode", "Mac freiräumen für Speed-Modus"), isOn: Binding(
                get: { s?.focus?.active ?? false }, set: { on in Task { await watch.focus(on) } }))
                .help(L("Quits the Claude app and every Claude Code session until the speed mode has worked off the backlog, then starts Claude again (deploys speed focus).",
                        "Beendet die Claude-App und alle Claude-Code-Sitzungen, bis der Speed-Modus den Rückstau abgearbeitet hat, und startet Claude danach wieder (deploys speed focus)."))
            if let s, !SpeedText.focus(s).isEmpty { Text(SpeedText.focus(s)).font(.caption).foregroundStyle(.secondary) }
            if let s, s.active == true {
                Text(SpeedText.why(s)).font(.caption).foregroundStyle(.secondary)
                Text(SpeedText.line(s)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if let m = watch.message { Text(m).font(.caption).foregroundStyle(.secondary) }
        } header: {
            Text(L("Speed mode", "Speed-Modus"))
        }
        .disabled(watch.busy)
        .task { watch.start(); await watch.refresh() }
    }
}
