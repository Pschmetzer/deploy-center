// Deploy Center — "Relieve the Mac" in the performance panel: the ranked suggestions with one button each, a tick box
// per line and "Relieve now" (one confirmation that lists them), what is paused with Resume, the "never suggest" list
// and a small history. The logic is app/Relief.swift. Every action here comes from a click; only resuming happens on its
// own (calm for 10 minutes, 30 minutes after the pause at the latest, when Deploy Center quits or starts again).

import AppKit
import SwiftUI

/// The real kill, start time and `ps -o lstart=`.
struct SystemReliefSignals: ReliefSignals {
    func signal(_ pid: Int32, _ sig: Int32) -> Bool { kill(pid, sig) == 0 }
    func startTime(_ pid: Int32) -> UInt64? { Tool.startTime(pid) }
    func lstart(_ pid: Int32) -> String? {
        let out = ReliefCenter.run("/bin/ps", ["-o", "lstart=", "-p", String(pid)])
        let s = out.split(whereSeparator: { $0 == " " || $0 == "\n" }).joined(separator: " ")
        return s.isEmpty ? nil : s
    }

    /// `ps -o pid=,lstart=` for all of them in one call: a pause of a tree of 30 must not run 30 `ps` on the main
    /// actor (the Mac is overloaded whenever this is offered). Same format as `lstart(_:)`.
    static func lstarts(_ pids: [Int32]) -> [Int32: String] {
        guard !pids.isEmpty else { return [:] }
        return parseLstarts(ReliefCenter.run("/bin/ps", ["-o", "pid=,lstart=", "-p", pids.map(String.init).joined(separator: ",")]))
    }
    static func parseLstarts(_ text: String) -> [Int32: String] {
        var out: [Int32: String] = [:]
        for line in text.split(separator: "\n") {
            let w = line.split(separator: " ")
            guard w.count > 1, let pid = Int32(w[0]) else { continue }
            out[pid] = w.dropFirst().joined(separator: " ")
        }
        return out
    }
}

@MainActor
final class ReliefCenter: ObservableObject {
    static let shared = ReliefCenter()
    @Published private(set) var load: ReliefLoad?
    @Published private(set) var suggestions: [ReliefSuggestion] = []
    @Published var ticked: Set<String> = []
    @Published private(set) var paused: [PausedEntry] = []
    @Published private(set) var records: [ReliefRecord] = []
    @Published private(set) var message: String?
    /// What a run of clicks could not do (collected by `perform`, said behind the RAM line by `measured`).
    private var failures: [String] = []
    @Published private(set) var busy = false

    private var ledger: PauseLedger
    private var history: ReliefHistory
    private var calm = CalmTimer()
    private var procs: [ReliefProc] = []
    private var lastStep = Date.distantPast
    private var again: Task<Void, Never>?
    /// Since when and why an app is on the "never suggest" list.
    @Published private(set) var neverNotes = ReliefNever()

    static var dir: URL { PerfMonitor.agentFile.deletingLastPathComponent() }

    private init() {
        ledger = PauseLedger(file: Self.dir.appendingPathComponent("relief-paused.json"), sig: SystemReliefSignals())
        history = ReliefHistory(file: Self.dir.appendingPathComponent("relief-history.json"))
        // Left over from a crash or a force quit: resume now, nothing stays frozen.
        if !ledger.entries.isEmpty { ledger.resumeAll() }
        records = history.records
        neverNotes = ReliefNever.read(Self.neverFile)
    }

    /// Every 30 s from PerfMonitor: the trigger, the suggestions while the Mac is overloaded, and resuming.
    func tick() async {
        let perf = PerfMonitor.shared
        // Only a fresh reading counts; without one the calm time starts over, but the 30-minute limit still applies.
        var l: ReliefLoad?
        if let s = perf.status, Date().timeIntervalSince1970 - Double(s.time) < 180 {
            l = ReliefLoad(s, thermal: perf.thermalState.rawValue, configured: Self.configuredMaxLoad())
        }
        if l != load { load = l }
        let isCalm = calm.feed(low: l?.low ?? false)
        if Date().timeIntervalSince(lastStep) >= 55 {
            lastStep = Date()
            let names = ledger.step(calm: isCalm)
            if !names.isEmpty { message = L("Resumed: ", "Fortgesetzt: ") + names.map(Demo.mask).joined(separator: ", ") }
        }
        if ledger.entries != paused { paused = ledger.entries }
        if l?.high ?? false { await replan() } else if !suggestions.isEmpty { suggestions = []; ticked = [] }
    }

    /// perf.json's maxLoadPerCore, for a status from `deploys perf status` (only the agent's status carries the limits).
    static func configuredMaxLoad() -> Double? {
        guard let d = try? Data(contentsOf: QuitApps.confFile),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return (o["maxLoadPerCore"] as? NSNumber)?.doubleValue
    }

    func replan() async {
        let text = await Self.psText()
        procs = ReliefPlanner.parsePS(text)
        let perf = PerfMonitor.shared, q = AppQuitter.shared
        var inp = ReliefInputs()
        inp.load = load ?? ReliefLoad(perCore: 0)
        inp.apps = q.apps.map { ReliefApp(id: $0.id, name: $0.name, pid: $0.pid, mb: $0.mb, idleMin: $0.idleMin, front: $0.front, path: $0.path) }
        inp.runs = perf.runs
        inp.docker = perf.docker
        inp.sessions = LocalSessionsMonitor.shared.snapshot?.sessions ?? []
        inp.procs = procs
        inp.never = Set(q.config.neverSuggest)
        inp.paused = Set(ledger.entries.map(\.target))
        inp.cooling = ledger.cooling()
        inp.ownBundle = Bundle.main.bundleIdentifier ?? ""
        var plan = ReliefPlanner.plan(inp)
        // lsof only when something would be paused: this runs every 30 s on a Mac that is already overloaded.
        if plan.contains(where: { $0.action == .pause }) {
            inp.listening = ReliefPlanner.listeningPids(await Self.listeningText())
            inp.paused = Set(ledger.entries.map(\.target))
            plan = ReliefPlanner.plan(inp)
        }
        if plan != suggestions { suggestions = plan }
        ticked = ticked.intersection(plan.map(\.id))
    }

    /// One click on a suggestion's button (or one line of "Relieve now").
    /// True when it was done (asked to quit, paused, stopped).
    @discardableResult
    func perform(_ s: ReliefSuggestion, _ action: ReliefAction) async -> Bool {
        let before = load
        var ok = false
        message = nil   // what is said below is about this click only
        defer {
            // Not done: say why (or that the target is gone), so a click never does nothing silently; `measured` puts it behind the RAM line.
            if !ok && action != .hint { failures.append(message ?? L("\(Demo.mask(s.name)) is already gone; nothing done", "\(Demo.mask(s.name)) ist schon weg; nichts getan")) }
        }
        switch action {
        case .quitApp:
            if let a = AppQuitter.shared.apps.first(where: { $0.id == s.target }), !a.front {
                ok = AppQuitter.shared.quitNow(a, why: "clicked in Relieve the Mac")
                message = ok ? L("Asked \(Demo.mask(s.name)) to quit", "\(Demo.mask(s.name)) zum Beenden aufgefordert")
                             : L("\(Demo.mask(s.name)) is in front or already gone", "\(Demo.mask(s.name)) ist vorne oder schon beendet")
            }
        case .pause:
            guard let pid = Int32(s.target) else { return false }
            // A fresh look right before the signal: still there, still without a terminal.
            let text = await Self.psText()
            let now = ReliefPlanner.parsePS(text)
            let tree = ReliefPlanner.tree(pid, now)
            let ls = await Task.detached { SystemReliefSignals.lstarts(tree) }.value
            // A session only while it still waits for you: read after the last await, so nothing changes before the signal.
            let waiting = s.kind != .session || (LocalSessionsMonitor.shared.snapshot?.sessions.first { $0.pid == Int(pid) }?.idle ?? false)
            guard waiting, let root = now.first(where: { $0.pid == pid }), root.detached else {
                message = L("\(Demo.mask(s.name)) changed meanwhile; not paused", "\(Demo.mask(s.name)) hat sich geändert; nicht pausiert"); break
            }
            if ReliefPlanner.hasListener(tree, listening: ReliefPlanner.listeningPids(await Self.listeningText())) {
                message = L("\(Demo.mask(s.name)) listens on a port; not paused", "\(Demo.mask(s.name)) lauscht auf einem Port; nicht pausiert"); break
            }
            ok = ledger.pause(target: s.target, kind: s.kind, name: s.name, mb: s.mb, pids: tree, lstarts: ls) != nil
            message = ok ? L("Paused \(Demo.mask(s.name)); resumes by itself within 30 min", "\(Demo.mask(s.name)) pausiert; läuft spätestens in 30 min von selbst weiter")
                         : L("Could not pause \(Demo.mask(s.name))", "\(Demo.mask(s.name)) ließ sich nicht pausieren")
            paused = ledger.entries
        case .stopRun:
            if let r = PerfMonitor.shared.runs.first(where: { String($0.pid) == s.target }) { ok = await PerfMonitor.shared.stopRun(r) }
        case .stopDocker:
            // Only a stack that is still idle (it may have got work since the list was made).
            if let d = PerfMonitor.shared.docker.first(where: { $0.stack == s.target }), d.running > 0, !d.active, !d.always {
                ok = await PerfMonitor.shared.act(s.target, wake: false)
            } else {
                message = L("\(Demo.mask(s.name)) is in use now; not stopped", "\(Demo.mask(s.name)) wird jetzt benutzt; nicht gestoppt")
            }
        case .endSession:
            if let c = LocalSessionsMonitor.shared.snapshot?.sessions.first(where: { String($0.pid) == s.target }) {
                ok = await LocalSessionsMonitor.shared.close(c)
            }
        case .hint:
            return false
        }
        if ok, let b = before {
            history.add(ReliefRecord(at: Date().timeIntervalSince1970, action: action, kind: s.kind, name: s.name, mb: s.mb,
                                     loadBefore: b.perCore, freeBefore: b.freePct))
            records = history.records
            measureAgain()
        }
        ticked.remove(s.id)
        return ok
    }

    /// The figures 30 seconds after the last action, read fresh (the agent's file may be a minute old).
    private func measureAgain() {
        again?.cancel()
        again = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled, let s = try? await Tool.json(["perf", "status", "--json"], as: PerfStatus.self, timeout: 30), let self else { return }
            self.history.measured(load: s.load.perCore, free: s.memory?.freePct, at: Double(s.time))
            self.records = self.history.records
        }
    }

    /// Runs `work`, then says how much memory became free.
    func measured(_ work: () async -> Void) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let before = MemoryNow.availableMB()
        failures = []
        await work()
        // Quitting apps and containers take a few seconds to give their memory back.
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        let parts = ([MemoryNow.freedText(before: before, after: MemoryNow.availableMB())] + failures).compactMap { $0 }
        if !parts.isEmpty { message = parts.joined(separator: " · ") }
        failures = []
    }

    func resume(_ e: PausedEntry) {
        let n = ledger.resume(e.target)
        paused = ledger.entries
        message = L("Resumed \(Demo.mask(e.name)) (\(n) processes)", "\(Demo.mask(e.name)) fortgesetzt (\(n) Prozesse)")
    }

    /// Resume, then quit the tree the usual way (deploys perf reap --pid): a stopped process is not in its list.
    func resumeAndQuit(_ e: PausedEntry) async {
        _ = ledger.resume(e.target)
        paused = ledger.entries
        try? await Task.sleep(nanoseconds: 500_000_000)
        do {
            _ = try await Tool.run(["perf", "reap", "--pid", e.target, "--yes"], timeout: 60)
            message = L("Quit \(Demo.mask(e.name))", "\(Demo.mask(e.name)) beendet")
        } catch { message = LogTools.maskSecrets(error.localizedDescription) }
        await PerfMonitor.shared.refreshRuns(force: true)
    }

    /// Deploy Center quits: nothing stays paused.
    func resumeAll() { ledger.resumeAll(); paused = [] }

    /// "Relieve now": the ticked lines, after one confirmation that lists them. The plan is made again after the
    /// answer (the alert may stay open for minutes) and only what is still suggested runs.
    func relieveNow() async {
        let chosen = suggestions.filter { ticked.contains($0.id) && $0.action != .hint }
        guard !chosen.isEmpty, !busy else { return }
        let a = NSAlert()
        a.messageText = L("Relieve the Mac now?", "Mac jetzt entlasten?")
        a.informativeText = chosen.map { "• \($0.action.title.replacingOccurrences(of: " …", with: "")): \(Demo.mask($0.name)) – \($0.frees)" }.joined(separator: "\n")
            + "\n\n" + L("Apps quit like ⌘Q (unsaved documents ask first). Paused processes resume by themselves within 30 minutes.",
                         "Apps werden wie mit ⌘Q beendet (ungesicherte Dokumente fragen vorher). Pausierte Prozesse laufen spätestens nach 30 Minuten weiter.")
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.addButton(withTitle: L("Relieve now", "Jetzt entlasten"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        await measured {
        // Fresh figures after the answer: what changed while the question was open drops out.
        await PerfMonitor.shared.refreshDocker(force: true)
        await PerfMonitor.shared.refreshRuns(force: true)
        await LocalSessionsMonitor.shared.refresh()
        await AppQuitter.shared.refreshApps()
        await replan()
        for s in suggestions where chosen.contains(where: { $0.id == s.id && $0.action == s.action }) { await perform(s, s.action) }
        }
        ticked = []
    }

    func never(_ id: String, on: Bool) {
        let q = AppQuitter.shared
        q.config.neverSuggest.removeAll { $0 == id }
        if on { q.config.neverSuggest.append(id) }
        q.save()
        syncNever()
        suggestions.removeAll { $0.kind == .app && q.config.neverSuggest.contains($0.target) }
    }

    private static var neverFile: URL { dir.appendingPathComponent("relief-never.json") }
    /// Takes over what changed in perf.json, also from outside the app.
    func syncNever() { note { $0.sync(AppQuitter.shared.config.neverSuggest) } }
    func keepNever(_ id: String) { note { $0.keep(id) } }
    func neverReason(_ id: String, _ text: String) { note { $0.reason(id, text) } }
    private func note(_ change: (inout ReliefNever) -> Void) {
        var n = neverNotes; change(&n)
        guard n != neverNotes else { return }
        neverNotes = n; n.write(Self.neverFile)
    }

    /// `ps` through Tool.exec: no waiting thread, ended after 8 s (a stuck ps must not freeze the panel).
    static func psText() async -> String {
        let r = await Tool.exec("/bin/ps", ["-axo", "pid=,ppid=,pcpu=,rss=,tty=,comm="], env: ["LC_ALL": "C"], timeout: 8)
        return String(decoding: r.out, as: UTF8.self)
    }

    /// The pids that hold a listening TCP port ("" -> none known, e.g. lsof timed out).
    static func listeningText() async -> String {
        let r = await Tool.exec("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fp"], env: ["LC_ALL": "C"], timeout: 8)
        return String(decoding: r.out, as: UTF8.self)
    }

    nonisolated static func run(_ exe: String, _ args: [String]) -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        var env = ProcessInfo.processInfo.environment; env["LC_ALL"] = "C"; p.environment = env
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

/// In the performance panel, under the gauges: shown while the Mac is overloaded, or while something is paused.
struct ReliefSection: View {
    @ObservedObject var r = ReliefCenter.shared
    @ObservedObject var perf = PerfMonitor.shared
    @State private var showNever = false
    @State private var showHistory = false

    var body: some View {
        let high = r.load?.high ?? false
        let recent = r.records.last.map { Date().timeIntervalSince1970 - $0.at < 86400 } ?? false
        let showSection = high || !r.paused.isEmpty || recent
        Button(L("End of day …", "Feierabend …")) { Task { await r.endOfDay() } }
            .buttonStyle(.link).font(.caption).disabled(r.busy)
            .help(L("Idle Docker stacks, dev servers and idle Claude sessions, after a preview.",
                    "Ungenutzte Docker-Stacks, Dev-Server und ruhende Claude-Sitzungen, nach einer Vorschau."))
        if let m = r.message, !showSection { Text(m).font(.caption).foregroundStyle(.secondary) }
        if showSection {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Relieve the Mac", "Mac entlasten")).font(.subheadline.weight(.semibold))
                if high, let l = r.load {
                    Text(L("Overloaded: ", "Überlastet: ") + l.reasons.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    if r.suggestions.isEmpty {
                        Text(L("Nothing to suggest right now.", "Gerade nichts vorzuschlagen.")).font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(r.suggestions) { s in row(s) }
                    if let s = perf.status {
                        Text(L("Load brake: \(s.checks.running) of \(s.checks.cap) heavy checks running. ", "Lastbremse: \(s.checks.running) von \(s.checks.cap) schweren Checks laufen. ") + PerfText.admit(s))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if r.suggestions.contains(where: { $0.action != .hint }) {
                        HStack {
                            Spacer()
                            Button(L("Relieve now (\(r.ticked.count)) …", "Jetzt entlasten (\(r.ticked.count)) …")) { Task { await r.relieveNow() } }
                                .disabled(r.ticked.isEmpty || r.busy)
                                .help(L("Runs the ticked lines after one confirmation.", "Führt die angehakten Zeilen nach einer Bestätigung aus."))
                        }
                    }
                }
                if !r.paused.isEmpty {
                    Text(L("Paused", "Pausiert")).font(.caption.weight(.semibold))
                    ForEach(r.paused) { e in
                        HStack {
                            let left = max(0, Int((e.deadline - Date().timeIntervalSince1970) / 60))
                            Text(Demo.mask(e.name) + L(" – resumes within \(left) min", " – läuft in spätestens \(left) min weiter")).font(.callout).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button(L("Resume", "Fortsetzen")) { r.resume(e) }.controlSize(.small)
                            if e.kind == .background {
                                Button(L("Quit", "Beenden")) { Task { await r.resumeAndQuit(e) } }.controlSize(.small)
                            }
                        }
                    }
                }
                HStack(spacing: 12) {
                    if !r.records.isEmpty {
                        Button(showHistory ? L("Hide history", "Verlauf ausblenden") : L("History (\(r.records.count))", "Verlauf (\(r.records.count))")) { showHistory.toggle() }
                            .buttonStyle(.link).font(.caption)
                    }
                    Button(L("Never suggest …", "Nie vorschlagen …")) { showNever.toggle() }.buttonStyle(.link).font(.caption)
                }
                if let last = r.records.last, Date().timeIntervalSince1970 - last.at < 600 {
                    let what = "\(Demo.mask(last.name)) \(last.action.verb)"
                    let figures = last.soon ?? L("measured again 30 s later", "wird nach 30 s neu gemessen")
                    Text(L("Before and after: \(what) · \(figures)", "Vorher und nachher: \(what) · \(figures)"))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if showHistory { ReliefHistoryList(records: r.records) }
                if showNever { ReliefNeverList() }
                if let m = r.message { Text(m).font(.caption).foregroundStyle(.secondary) }
                Text(L("Nothing is paused, quit or stopped without your click. Paused processes resume when the Mac is calm, after 30 minutes at the latest, and when Deploy Center quits.",
                       "Ohne deinen Klick wird nichts pausiert, beendet oder gestoppt. Pausierte Prozesse laufen weiter, sobald der Mac ruhig ist, spätestens nach 30 Minuten und wenn Deploy Center beendet wird."))
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func row(_ s: ReliefSuggestion) -> some View {
        HStack(alignment: .top) {
            if s.action == .hint {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
            } else {
                Toggle("", isOn: Binding(get: { r.ticked.contains(s.id) }, set: { on in
                    if on { r.ticked.insert(s.id) } else { r.ticked.remove(s.id) }
                }))
                .toggleStyle(.checkbox).labelsHidden()
                .accessibilityLabel(L("Include \(Demo.mask(s.name))", "\(Demo.mask(s.name)) einbeziehen"))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(Demo.mask(s.name) + " – " + s.frees).font(.callout).lineLimit(1).truncationMode(.middle)
                Text(s.kind == .system ? s.detail : Demo.mask(s.detail)).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(s.kind == .system ? 3 : 1).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let alt = s.alternative {
                Button(alt.title) { Task { await r.measured { await r.perform(s, alt) } } }.controlSize(.small).disabled(r.busy)
            }
            if s.action != .hint {
                Button(s.action.title) { Task { await r.measured { await r.perform(s, s.action) } } }.controlSize(.small).disabled(r.busy)
            }
        }
    }
}

/// The last records, newest first, with what the load did afterwards (from perf/history.jsonl).
struct ReliefHistoryList: View {
    let records: [ReliefRecord]
    /// Read once when the list opens (and after a new record), not on every redraw.
    @State private var points: [PerfHistoryPoint] = []
    var body: some View {
        ForEach(Array(records.suffix(10).reversed())) { rec in
            Text("\(uiDate(Date(timeIntervalSince1970: rec.at), date: .numeric, time: .shortened)) · \(Demo.mask(rec.name)) \(rec.action.verb) · \(rec.effect(points))")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        if records.count > 10 {
            Text(L("The newest 10 of \(records.count).", "Die neuesten 10 von \(records.count).")).font(.caption2).foregroundStyle(.secondary)
        }
        Text(L("Kept on this Mac only (perf/relief-history.json). What happened afterwards, not proof of the cause.",
               "Nur auf diesem Mac (perf/relief-history.json). Was danach geschah, kein Beweis für die Ursache."))
            .font(.caption2).foregroundStyle(.secondary)
            .task(id: records.count) {
                let file = PerfHistory.file, since = Int(records.map(\.at).min() ?? 0)
                points = await Task.detached { ReliefHistoryPoints.load(file, since: since) }.value
            }
    }
}

/// The "never suggest" list: the ones on it with date, reason and a question after 30 days, then the running apps the
/// planner may offer.
struct ReliefNeverList: View {
    @ObservedObject var q = AppQuitter.shared
    @ObservedObject var r = ReliefCenter.shared
    var body: some View {
        let running = q.apps.filter { QuitApps.allowed($0.id) }
        let listed = q.config.neverSuggest
        ForEach(listed, id: \.self) { id in
            let app = running.first { $0.id == id }
            ReliefNeverRow(id: id, name: Demo.mask(app?.name ?? id) + (app == nil ? L(" (not running)", " (läuft nicht)") : ""),
                           note: r.neverNotes.entries[id], due: r.neverNotes.due(id))
        }
        ForEach(running.filter { !listed.contains($0.id) }) { a in
            Toggle(isOn: Binding(get: { false }, set: { r.never(a.id, on: $0) })) { Text(Demo.mask(a.name)).font(.callout) }
                .toggleStyle(.checkbox)
        }
        Text(L("Ticked apps are never suggested. Claude, terminals, Xcode, Finder and Deploy Center never are anyway.",
               "Angehakte Apps werden nie vorgeschlagen. Claude, Terminals, Xcode, Finder und Deploy Center ohnehin nie."))
            .font(.caption2).foregroundStyle(.secondary)
            .task(id: listed) { r.syncNever() }
    }
}

private struct ReliefNeverRow: View {
    let id: String
    let name: String
    let note: ReliefNever.Entry?
    let due: Bool
    @State private var reason = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Toggle(isOn: Binding(get: { true }, set: { ReliefCenter.shared.never(id, on: $0) })) { Text(name).font(.callout) }
                    .toggleStyle(.checkbox)
                if let n = note {
                    Text(L("since ", "seit ") + uiDate(Date(timeIntervalSince1970: n.since), date: .numeric, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                TextField(L("Reason", "Grund"), text: $reason).textFieldStyle(.roundedBorder).font(.caption).frame(maxWidth: 180)
                    .focused($editing)
                    .onSubmit { save() }
                    .onChange(of: editing) { if !editing { save() } }
            }
            if due {
                HStack {
                    Text(L("On the list for 30 days. Still needed?", "Seit 30 Tagen auf der Liste. Noch nötig?")).font(.caption).foregroundStyle(Color.warningText)
                    Button(L("Keep", "Behalten")) { ReliefCenter.shared.keepNever(id) }
                    Button(L("Take off", "Entfernen")) { ReliefCenter.shared.never(id, on: false) }
                }
                .controlSize(.small)
            }
        }
        // A reason could name a project: demo mode shows a stand-in.
        .onAppear { reason = Demo.mask(note?.reason ?? "") }
    }

    private func save() { if !Demo.on { ReliefCenter.shared.neverReason(id, reason) } }
}
