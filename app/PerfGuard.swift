// Deploy Center — The performance guard in the menu bar: a green, yellow or red dot for how full the Mac is, and in
// the menu the reason, the biggest consumers and whether a heavy check may start now. The figures come from
// `deploys perf status --json` (lib/perf.sh); when the launchd agent runs (deploys perf install), its status.json
// is read instead, so nothing is started every half minute. Read-only: nothing is stopped from here.

import AppKit
import SwiftUI

struct PerfStatus: Decodable, Equatable {
    struct Group: Decodable, Equatable {
        let key: String; let label: String; let count: Int; let mb: Int
        /// The history does not count the processes (a replay): then without "(0)".
        var title: String { count > 0 ? "\(label) (\(count))" : label }
    }
    struct Load: Decodable, Equatable { let one: Double; let cores: Int; let perCore: Double }
    struct Swap: Decodable, Equatable { let usedMB: Int; let freeMB: Int?; let swapoutMBPerMin: Double?; var totalMB: Int? = nil }
    struct Memory: Decodable, Equatable { let freePct: Double? }
    struct Pressure: Decodable, Equatable { let level: Int? }
    /// The limits the gauges are coloured by and the free disk (lib/perf.sh perf_with_limits; only from the agent).
    struct Limits: Decodable, Equatable { let maxLoadPerCore: Double?; let redLoadPerCore: Double?; let maxSwapUsedMB: Int?; let minFreeDiskGB: Int? }
    struct Disk: Decodable, Equatable { let freeGB: Double? }
    struct Checks: Decodable, Equatable {
        /// One running check with what it costs (lib/perf.sh perf_procs).
        struct Run: Decodable, Equatable { let name: String; let weight: Double? }
        let running: Int; let cap: Int; var runs: [Run]? = nil
    }
    struct Proc: Decodable, Equatable { let name: String; let mb: Int; let group: String? }
    let time: Int
    let level: String
    let reasons: [String]
    let admit: Bool
    /// Why the gate is closed; empty while it is open.
    var hold: [String] = []
    let load: Load
    let swap: Swap
    let checks: Checks
    let claudeSessions: Int
    let groups: [Group]
    /// The biggest processes, biggest first.
    var top: [Proc] = []
    /// Pressure at warn, swapping, little memory or swap free (lib/perf.sh); missing from older agents.
    var memoryTight: Bool? = nil
    var memory: Memory? = nil
    var pressure: Pressure? = nil
    var limits: Limits? = nil
    var disk: Disk? = nil

    /// Tolerant: the agent and the script may differ in version; a missing part is a neutral value, not "no status".
    init(from d: Decoder) throws {
        let l = Lax(d)
        guard let t = l.num("time") else { throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "perf status without time")) }
        time = Int(t); level = l.str("level") ?? "unknown"   // a broken measurement is grey, not "all good"
        reasons = l.list("reasons"); admit = l.bool("admit") ?? true; hold = l.list("hold")
        load = l.obj("load") ?? Load(one: 0, cores: 1, perCore: 0)
        swap = l.obj("swap") ?? Swap(usedMB: 0, freeMB: nil, swapoutMBPerMin: nil)
        checks = l.obj("checks") ?? Checks(running: 0, cap: 0)
        claudeSessions = l.num("claudeSessions").map { Int($0) } ?? 0; groups = l.list("groups"); top = l.list("top")
        memoryTight = l.bool("memoryTight"); memory = l.obj("memory"); pressure = l.obj("pressure"); limits = l.obj("limits"); disk = l.obj("disk")
    }
    init(time: Int, level: String, reasons: [String], admit: Bool, load: Load, swap: Swap, checks: Checks, claudeSessions: Int, groups: [Group]) {
        self.time = time; self.level = level; self.reasons = reasons; self.admit = admit; self.load = load; self.swap = swap
        self.checks = checks; self.claudeSessions = claudeSessions; self.groups = groups
    }
}

/// A Docker stack from `deploys perf docker --json` (lib/perfdocker.sh).
struct DockerStack: Decodable, Equatable, Identifiable {
    let stack: String; let kind: String; let running: Int; let total: Int; let memMB: Int; let active: Bool; let always: Bool
    var id: String { stack }
}

/// A process tree from `deploys perf reap --all --json` (lib/perfclean.sh): its class (check, testbrowser, mcp,
/// npmexec, devserver) and verdict (ok, hang, orphan, useless).
struct CheckRun: Decodable, Equatable, Identifiable {
    let pid: Int; let kind: String; let verdict: String; let reason: String; let key: String
    let ageS: Int; let mb: Int; let folder: String?
    enum CodingKeys: String, CodingKey { case pid, kind = "class", verdict, reason, key, ageS, mb, folder }
    var id: Int { pid }
    var flagged: Bool { verdict != "ok" }
    /// Verdict ok: a check or dev server somebody is working with. Its button says "anyway", in orange.
    var inUse: Bool { !flagged }
    var stopTitle: String { inUse ? L("Stop anyway", "Trotzdem beenden") : L("Stop", "Beenden") }
    var verdictText: String {
        switch verdict {
        case "hang": return L("hangs", "hängt")
        case "orphan": return L("orphaned", "verwaist")
        case "useless": return L("unused", "ungenutzt")
        default: return L("in use", "in Benutzung")
        }
    }
    var line: String {
        let place = folder.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "?"
        return "\(key) (\(kind)) – \(ageS / 60) min – \(PerfText.gb(mb)) – \(verdictText) (\(Demo.mask(place)))"
    }
}
private struct ReapAnswer: Decodable { let runs: [CheckRun] }

enum PerfLevel: String {
    case green, yellow, red
    var color: NSColor { self == .green ? .systemGreen : (self == .yellow ? .systemYellow : .systemRed) }
    var text: String {
        switch self {
        case .green: return L("Mac: room to spare", "Mac: genug Luft")
        case .yellow: return L("Mac: busy", "Mac: ausgelastet")
        case .red: return L("Mac: overloaded", "Mac: überlastet")
        }
    }
}

enum PerfText {
    static func gb(_ mb: Int) -> String { mb >= 1024 ? decimal(Double(mb) / 1024) + " GB" : "\(mb) MB" }
    /// "Claude Code sessions 5.8 GB" for the three biggest groups that are not "Other".
    static func top(_ s: PerfStatus, _ n: Int = 3) -> [String] {
        s.groups.filter { $0.key != "other" }.prefix(n).map { "\($0.title) – \(gb($0.mb))" }
    }
    static func admit(_ s: PerfStatus) -> String {
        s.admit ? L("Heavy checks may start now", "Schwere Checks dürfen jetzt starten")
                : L("Heavy checks wait for room", "Schwere Checks warten auf Platz")
    }
}

@MainActor
final class PerfMonitor: ObservableObject {
    static let shared = PerfMonitor()
    @Published private(set) var status: PerfStatus?
    @Published private(set) var docker: [DockerStack] = []
    /// Stacks the guard stopped (perf/docker-stopped.json): these get "Wake".
    @Published private(set) var stopped: [String] = []
    @Published private(set) var message: String?
    /// When `message` was set; it is shown with the time and cleared after `messageLife` seconds.
    @Published private(set) var messageAt: Date?
    /// Rows with a stop or wake under way ("run:<pid>", "stack:<name>"): shown with a spinner, button locked.
    @Published private(set) var busy: Set<String> = []
    static let messageLife: Double = 300
    @Published private(set) var runs: [CheckRun] = []
    /// The hottest CPU sensor in °C (Thermal.swift), read on the same 30 s beat; nil when the Mac gives none.
    @Published private(set) var cpuCelsius: Double?
    @Published private(set) var thermalState: ProcessInfo.ThermalState = .nominal
    @Published private(set) var fanRPM: Double?
    private var lastCoolingLog = Date.distantPast
    private var lastRuns = Date.distantPast
    private var task: Task<Void, Never>?
    private var lastDocker = Date.distantPast

    /// The last figures are over 3 minutes old and no new ones came: shown grey, not as the last colour.
    @Published private(set) var stale = false
    var level: PerfLevel? { stale ? nil : status.flatMap { PerfLevel(rawValue: $0.level) } }
    /// A reading was tried and none came (yet).
    @Published private(set) var tried = false
    /// A replay (PerfReplay.swift). Only the views read it, through the next four; whatever acts reads `status`.
    @Published private(set) var replay: PerfReplayFrame?
    func show(_ f: PerfReplayFrame?) { if f != replay { replay = f } }
    var now: Date { replay?.now ?? Date() }
    var shown: PerfStatus? { replay?.status ?? status }
    var shownRecent: [PerfHistoryPoint] { replay.map { PerfStats.since($0.points, $0.now.addingTimeInterval(-1800)) } ?? recent }
    /// The level, or why there is none.
    var health: PerfHealth { PerfHealth.of(shown, now: now) }
    /// The last half hour, for the pill's line and arrows.
    @Published private(set) var recent: [PerfHistoryPoint] = []

    nonisolated static func outdated(_ s: PerfStatus?, now: Date = Date()) -> Bool {
        s.map { now.timeIntervalSince1970 - Double($0.time) > 180 } ?? false
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                // Screens off: nobody looks; the agent keeps its own watch. Else the beat follows PollPace (battery, load, heat).
                if await MainActor.run(body: { PollPace.screensAsleep }) { try? await Task.sleep(nanoseconds: 30_000_000_000); continue }
                await self?.refresh()
                self?.refreshThermal()
                await self?.refreshDocker()
                await self?.refreshRuns()
                // Quitting the apps the person picked, when red with memory pressure (AppQuit.swift).
                // Only a fresh reading (at most 3 minutes old) counts; an old red one never quits anything.
                let s = self?.status
                let fresh = s.map { Date().timeIntervalSince1970 - Double($0.time) < 180 } ?? false
                await AppQuitter.shared.tick(level: fresh ? (s?.level ?? "unknown") : "unknown", memoryTight: fresh && (s?.memoryTight ?? false))
                await ReliefCenter.shared.tick()  // "Relieve the Mac": suggestions and resuming (ReliefView.swift)
                let f = await MainActor.run { PollPace.now }
                try? await Task.sleep(nanoseconds: UInt64(30 * f) * 1_000_000_000)
            }
        }
    }

    nonisolated static var fileDir: URL {
        (ProcessInfo.processInfo.environment["DEPLOYS_CONFIG"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/deploys")).appendingPathComponent("perf")
    }
    static var agentFile: URL { fileDir.appendingPathComponent("status.json") }

    /// The agent's file when it is at most 3 minutes old, else one `deploys perf status --json` (at most every minute).
    private var lastRun = Date.distantPast
    func refresh() async {
        defer {
            let old = Self.outdated(status); if old != stale { stale = old }
            if !tried { tried = true }
        }
        let file = PerfHistory.file
        let last = await Task.detached { PerfNames.masked(PerfHistory.read(file, minutes: 30)) }.value
        if last != recent { recent = last }
        let f = Self.agentFile
        if let a = try? FileManager.default.attributesOfItem(atPath: f.path), let m = a[.modificationDate] as? Date,
           Date().timeIntervalSince(m) < 180, let d = try? Data(contentsOf: f),
           let s = decodeAgentFile(d) {
            if s != status { status = s }
            return
        }
        guard Date().timeIntervalSince(lastRun) >= 60 else { return }
        lastRun = Date()
        if let s = try? await Tool.json(["perf", "status", "--json"], as: PerfStatus.self, timeout: 30), s != status { status = s }
    }

    private var loggedDecodeError = false
    /// The agent's file; a decoding error is written to the log once, not every 30 seconds.
    private func decodeAgentFile(_ d: Data) -> PerfStatus? {
        do { return try JSONDecoder().decode(PerfStatus.self, from: d) }
        catch {
            if !loggedDecodeError { loggedDecodeError = true; Log.write("perf status.json unreadable: \(error)") }
            return nil
        }
    }

    private var throttle = ThrottleWatch()
    func refreshThermal() {
        let c = ThermalSensor.shared.cpuCelsius().map { ($0 * 10).rounded() / 10 }
        if c != cpuCelsius { cpuCelsius = c }
        let t = ThermalSensor.state
        if t != thermalState { thermalState = t }
        if let msg = throttle.observe(t) {
            Notify.post(L("Mac is throttling", "Mac drosselt"), msg + L(" Heavy builds will be slow; Relieve the Mac may help.", " Schwere Builds werden langsam; „Mac entlasten“ kann helfen."))
        }
        let f = ThermalSensor.shared.fanRPM().map { $0.rounded() }
        if f != fanRPM { fanRPM = f }
        // One line a minute for the cooling-pad comparison (Cooling.swift); load only from a fresh status.
        guard c != nil, Date().timeIntervalSince(lastCoolingLog) >= 55 else { return }
        lastCoolingLog = Date()
        let now = Int(Date().timeIntervalSince1970)
        let lpc = status.flatMap { now - $0.time < 180 ? $0.load.perCore : nil }
        CoolingLog.append(CoolingSample(t: now, c: c, fan: f, st: t.rawValue, lpc: lpc, pad: CoolingLog.padOn))
    }

    /// The Docker stacks, at most every 5 minutes (docker stats takes a few seconds); force after a click.
    func refreshDocker(force: Bool = false) async {
        guard force || Date().timeIntervalSince(lastDocker) >= 300 else { return }
        lastDocker = Date()
        if let d = try? await Tool.json(["perf", "docker", "--json"], as: [DockerStack].self, timeout: 60), d != docker { docker = d }
        let f = Self.agentFile.deletingLastPathComponent().appendingPathComponent("docker-stopped.json")
        let keys = (try? Data(contentsOf: f)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?.keys.sorted() ?? []
        if keys != stopped { stopped = keys }
    }

    /// The running check runs, at most every 2 minutes.
    func refreshRuns(force: Bool = false) async {
        guard force || Date().timeIntervalSince(lastRuns) >= 120 else { return }
        lastRuns = Date()
        if let r = try? await Tool.json(["perf", "reap", "--all", "--json"], as: ReapAnswer.self, timeout: 60), r.runs != runs { runs = r.runs }
    }

    /// Is `now` still the run that was on screen? A process id can be given out again: class, name and folder
    /// must match and it must not be younger than it was (the script reports the age, not the start time).
    nonisolated static func sameRun(_ shown: CheckRun, _ now: CheckRun) -> Bool {
        shown.pid == now.pid && shown.kind == now.kind && shown.key == now.key && shown.folder == now.folder && now.ageS >= shown.ageS
    }

    /// From the menu, where one slip of the mouse would end a process: asks first.
    func confirmStopRun(_ r: CheckRun) async {
        let a = NSAlert()
        a.messageText = L("Stop this process?", "Diesen Prozess beenden?")
        a.informativeText = r.line + "\n" + L("Stops the process with everything under it.", "Beendet den Prozess mit allem darunter.")
        // The safe answer is the default (Return): stopping is the second button.
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.addButton(withTitle: L("Stop", "Beenden")).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        await stopRun(r)
    }

    /// Sets the line under the lists, stamps it and drops it after a few minutes (if nothing newer replaced it).
    private func say(_ text: String) {
        let at = Date()
        message = text; messageAt = at
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.messageLife * 1_000_000_000))
            guard let self, self.messageAt == at else { return }
            self.message = nil; self.messageAt = nil
        }
    }

    /// The message with its time, for the menu and the panel. Pure.
    static func stamped(_ text: String, at: Date?) -> String {
        guard let at else { return text }
        return uiTime(at) + "  " + text
    }

    var messageLine: String? { message.map { Self.stamped($0, at: messageAt) } }

    /// Stop one run with its whole process tree: only from a click. True when it was stopped.
    @discardableResult
    func stopRun(_ r: CheckRun) async -> Bool {
        let busyKey = "run:\(r.pid)"
        guard !busy.contains(busyKey) else { return false }
        busy.insert(busyKey); defer { busy.remove(busyKey) }
        // The list on screen can be two minutes old: looked at again right before.
        await refreshRuns(force: true)
        guard runs.contains(where: { Self.sameRun(r, $0) }) else {
            say(L("\(r.key) is no longer running; nothing was stopped.", "\(r.key) läuft nicht mehr; nichts wurde beendet."))
            return false
        }
        var ok = false
        do {
            _ = try await Tool.run(["perf", "reap", "--pid", String(r.pid), "--yes"], timeout: 60)
            say(L("Stopped \(r.key)", "\(r.key) beendet")); ok = true
        } catch { say(LogTools.maskSecrets(error.localizedDescription)) }
        await refreshRuns(force: true)
        return ok
    }

    /// Stop or wake one stack: only from a click. Containers, volumes and data stay.
    @discardableResult
    func act(_ stack: String, wake: Bool) async -> Bool {
        guard Store.safeArg(stack) else { say(L("The name starts with \"-\": not handed to the script.", "Der Name beginnt mit \"-\": nicht ans Skript übergeben.")); return false }
        let args = wake ? ["perf", "wake", stack] : ["perf", "stop", stack, "--yes"]
        let busyKey = "stack:\(stack)"
        guard !busy.contains(busyKey) else { return false }
        busy.insert(busyKey); defer { busy.remove(busyKey) }
        var ok = false
        do {
            _ = try await Tool.run(args, timeout: 120)
            say(wake ? L("Started \(stack)", "\(stack) gestartet") : L("Stopped \(stack)", "\(stack) gestoppt")); ok = true
        } catch { say(LogTools.maskSecrets(error.localizedDescription)) }
        await refreshDocker(force: true)
        return ok
    }

    /// Stop from the menu, where one click does it: a stack in use is asked about first.
    func stopFromMenu(_ d: DockerStack) async {
        if d.active, !SafeAlert.confirm(L("Stop \(Demo.mask(d.stack)) although it is in use?", "\(Demo.mask(d.stack)) stoppen, obwohl er in Benutzung ist?"),
                                        L("What talks to its containers now loses them. Containers, volumes and data stay; Wake starts it again.",
                                          "Was gerade mit seinen Containern spricht, verliert sie. Container, Volumes und Daten bleiben; „Wecken“ startet ihn wieder."),
                                        action: L("Stop anyway", "Trotzdem stoppen")) { return }
        await act(d.stack, wake: false)
    }

    /// The menu bar icon: the SF Symbol, and with a state the level's shape at its lower right, or `number` instead of
    /// it. Without a state it stays a template image (the menu bar tints it); with one it is drawn in the label color at
    /// draw time, so it still follows a light or dark menu bar, and the shape keeps its color.
    static func icon(_ symbol: String, health: PerfHealth?, number: String? = nil) -> NSImage {
        let conf = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        guard let base = NSImage(systemSymbolName: symbol, accessibilityDescription: "Deploy Center")?.withSymbolConfiguration(conf) else {
            return NSImage(size: NSSize(width: 16, height: 16))
        }
        guard let health else { base.isTemplate = true; return base }
        let d: CGFloat = 7
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: health.known == .red ? .bold : .medium)
        let wide = number.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) + 2 } ?? d
        let size = NSSize(width: base.size.width + wide + 1, height: base.size.height)
        let img = NSImage(size: size, flipped: false) { r in
            let symRect = NSRect(x: 0, y: 0, width: base.size.width, height: base.size.height)
            // The symbol in the label color: drawn, then colored over its own shape.
            let tinted = NSImage(size: base.size, flipped: false) { rr in
                base.draw(in: rr); NSColor.labelColor.set(); rr.fill(using: .sourceAtop); return true
            }
            tinted.draw(in: symRect)
            if let number {
                let text = number as NSString, h = text.size(withAttributes: [.font: font]).height
                text.draw(at: NSPoint(x: base.size.width + 2, y: (r.height - h) / 2), withAttributes: [.font: font, .foregroundColor: NSColor.labelColor])
            } else { PerfShape.draw(health, in: NSRect(x: r.maxX - d, y: 0, width: d, height: d)) }
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = "Deploy Center – " + health.text + (number.map { L(", load per core \($0)", ", Last pro Kern \($0)") } ?? "")
        return img
    }

    /// The level's small shape for the menu (not a template image, so the color stays).
    static func dot(_ level: PerfLevel) -> NSImage { PerfShape.image(.level(level)) }
}

/// The lines in the menu: level and reason, the biggest groups, sessions and checks, and whether a check may start.
struct PerfMenuSection: View {
    @ObservedObject var perf = PerfMonitor.shared

    var body: some View {
        if let s = perf.shown {
            Divider()
            Label {
                Text(perf.health.text + (perf.health.known == nil ? "" : s.reasons.first.map { " – " + $0 } ?? ""))
            } icon: { Image(nsImage: PerfShape.image(perf.health)) }
            if let why = perf.health.reason { Text(why).font(.caption) }
            ForEach(PerfText.top(s), id: \.self) { Text("   " + $0).font(.caption) }
            Text(L("\(s.claudeSessions) Claude Code sessions · \(s.checks.running) heavy checks (cap \(s.checks.cap))",
                   "\(s.claudeSessions) Claude-Code-Sitzungen · \(s.checks.running) schwere Checks (Grenze \(s.checks.cap))"))
                .font(.caption)
            Text(PerfText.admit(s)).font(.caption)
            if let h = CloudHint.line(level: perf.health.known, claudeSessions: s.claudeSessions) { Text(h).font(.caption) }
            if perf.replay != nil { Button(L("End replay", "Wiedergabe beenden")) { PerfReplay.shared.end() } } else { live }
        }
    }

    /// What runs right now, with its buttons: not during a replay.
    @ViewBuilder private var live: some View {
        if !perf.runs.isEmpty {
            let flagged = perf.runs.filter(\.flagged)
            // The flagged ones first, then the biggest of the rest.
            let shown = flagged + perf.runs.filter { !$0.flagged }.prefix(max(0, 10 - flagged.count))
            Menu(L("Processes (\(flagged.count) hung or unused)", "Prozesse (\(flagged.count) hängen oder ungenutzt)")) {
                ForEach(shown) { r in
                    Button((r.flagged ? "⚠︎ " : "") + L("Stop ", "Beenden: ") + r.line + " …") { Task { await perf.confirmStopRun(r) } }
                        .accessibilityLabel((r.flagged ? L("Warning: ", "Warnung: ") : "") + L("Stop ", "Beenden: ") + r.line)
                        .disabled(perf.busy.contains("run:\(r.pid)"))
                }
                Divider()
                Text(L("Stops the process with everything under it.", "Beendet den Prozess mit allem darunter."))
            }
        }
        let running = perf.docker.filter { $0.running > 0 }
        if !running.isEmpty || !perf.stopped.isEmpty {
            Menu(L("Docker (\(running.count) running)", "Docker (\(running.count) laufen)")) {
                ForEach(running) { d in
                    Button(L("Stop ", "Stoppen: ") + Demo.mask(d.stack) + " – \(PerfText.gb(d.memMB))" + (d.active ? L(" (in use)", " (in Benutzung)") : "")) {
                        Task { await perf.stopFromMenu(d) }
                    }
                    .disabled(d.always || perf.busy.contains("stack:\(d.stack)"))
                }
                if !perf.stopped.isEmpty { Divider() }
                ForEach(perf.stopped, id: \.self) { k in
                    Button(L("Wake ", "Wecken: ") + Demo.mask(k)) { Task { await perf.act(k, wake: true) } }
                }
                Divider()
                Text(L("Stop keeps containers, volumes and data.", "Stoppen behält Container, Volumes und Daten."))
            }
        }
        if let m = perf.messageLine { Text(m).font(.caption).foregroundStyle(.secondary) }
    }
}

/// In the main window, next to the build costs: a dot and "Mac: room to spare", busy or overloaded. A click opens the
/// panel with the reason, the biggest consumers, the processes and the Docker stacks, each with its button.
struct PerfPill: View {
    @ObservedObject var perf = PerfMonitor.shared
    @AppStorage("perfIndicator") private var perfIndicator = true
    @State private var open = false

    var body: some View {
        // Group, so the monitor starts even before there is a first figure (and without the menu bar icon).
        Group { pill }.task { perf.start() }
    }

    @ViewBuilder private var pill: some View {
        if perfIndicator, perf.shown != nil || perf.tried {
            Button { open.toggle() } label: {
                // The full pill where there is room, else without the line and the figures.
                ViewThatFits(in: .horizontal) { label(full: true); label(full: false) }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).font(.callout)
            .help(help)
            .accessibilityLabel(PerfPillText.title(perf.health, perf.shown))
            .accessibilityValue(spoken)
            .popover(isPresented: $open, arrowEdge: .bottom) { PerfPanel().frame(width: 460) }
            .padding(.trailing, 8)
        }
    }

    private var loadTrend: PerfTrend? { PerfTrend.of(perf.shownRecent, now: perf.now, least: 0.15) { $0.lpc } }
    private var swapTrend: PerfTrend? { PerfTrend.of(perf.shownRecent, now: perf.now, least: 0.25) { $0.swap.map { Double($0) / 1024 } } }

    private var help: String {
        if let why = perf.health.reason { return why }
        return perf.shown?.reasons.first ?? L("Memory pressure, swap and load of this Mac", "Speicherdruck, Swap und Last dieses Macs")
    }

    /// The figures and arrows as words.
    private var spoken: String {
        guard perf.health.known != nil, let s = perf.shown else { return perf.health.reason ?? "" }
        var parts = [L("load ", "Last ") + decimal(s.load.one)]
        if let t = loadTrend { parts[0] += " " + t.text }
        if let p = PerfPillText.pressure(s) { parts.append(p) }
        parts.append(L("swap ", "Swap ") + PerfText.gb(s.swap.usedMB))
        if let t = swapTrend { parts[parts.count - 1] += " " + t.text }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private func label(full: Bool) -> some View {
        let h = perf.health
        HStack(spacing: 5) {
            if perf.replay != nil { Image(systemName: "clock.arrow.circlepath").foregroundStyle(.purple).accessibilityLabel(L("Replay", "Wiedergabe")) }
            Image(nsImage: PerfShape.image(h))
            Text(PerfPillText.title(h, perf.shown)).lineLimit(1).fixedSize().foregroundStyle(h.known == .yellow || h.known == .red ? Color.primary : Color.secondary)
            if full, let s = perf.shown, h.known != nil {
                if perf.shownRecent.count >= 2 {
                    PerfSparkline(points: perf.shownRecent, to: perf.now, limit: s.limits?.maxLoadPerCore ?? 1)
                        .stroke(.secondary, style: StrokeStyle(lineWidth: 1, lineJoin: .round)).frame(width: 36, height: 12)
                }
                HStack(spacing: 2) {
                    Text(L("load ", "Last ") + decimal(s.load.one))
                    if let t = loadTrend { Image(systemName: t.symbol) }
                    if let p = PerfPillText.pressure(s) { Text("· " + p) }
                    if let t = swapTrend, t != .flat { Text(L("· swap", "· Swap")); Image(systemName: t.symbol) }
                }
                .font(.caption).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                if perf.replay == nil, let c = perf.cpuCelsius {
                    Text(String(format: "· %.0f °C", c)).monospacedDigit().fixedSize()
                        .foregroundStyle(perf.thermalState.rawValue >= 2 ? Color.red : (perf.thermalState == .fair ? Color.orange : Color.secondary))
                }
                TimelineView(.periodic(from: .now, by: 20)) { t in
                    Text("· " + PerfPillText.age(s.time, now: perf.replay?.now ?? t.date)).font(.caption).foregroundStyle(.secondary).fixedSize()
                }
            }
            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// The performance guard's panel: what the menu shows, with room for every line.
struct PerfPanel: View {
    @ObservedObject var perf = PerfMonitor.shared
    @State private var contentHeight: CGFloat = 400

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The level and the reason stay in view while the rest scrolls.
            PerfHeadline(perf: perf).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
            PerfReplayBar().padding(.horizontal, 14).padding(.bottom, 8)
            Divider()
            // As tall as its content; on a small screen it scrolls instead of running off it.
            ScrollView {
                content.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
            }
            .frame(height: min(contentHeight, max(340, (NSScreen.main?.visibleFrame.height ?? 900) - 140)))
        }
        .task { await perf.refreshRuns(force: true); await perf.refreshDocker(force: true) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let s = perf.shown {
                PerfGauges(s: s)
                Text(L("Load \(decimal(s.load.one)) on \(s.load.cores) cores · swap \(PerfText.gb(s.swap.usedMB)) · \(s.claudeSessions) Claude Code sessions · \(s.checks.running) heavy checks (cap \(s.checks.cap))",
                       "Last \(decimal(s.load.one)) auf \(s.load.cores) Kernen · Swap \(PerfText.gb(s.swap.usedMB)) · \(s.claudeSessions) Claude-Code-Sitzungen · \(s.checks.running) schwere Checks (Grenze \(s.checks.cap))"))
                    .font(.caption).foregroundStyle(.secondary)
                Text(PerfText.admit(s)).font(.caption)
                if let h = CloudHint.line(level: perf.health.known, claudeSessions: s.claudeSessions) { Text(h).font(.callout).foregroundStyle(Color.warningText) }
                if perf.replay == nil {
                    PerfWaitingList()
                    ReliefSection()
                }
                Divider()
                PerfHistoryCharts(s: s)
                Divider()
                if perf.replay == nil {
                    CoolingCard()
                    Divider()
                }
                Text(L("Biggest consumers", "Größte Verbraucher")).font(.subheadline.weight(.semibold))
                PerfConsumerBars(s: s)
            } else {
                Text(L("No figures yet.", "Noch keine Werte.")).foregroundStyle(.secondary)
            }
            if perf.replay == nil { live }
        }
        .padding(14)
    }

    /// What runs right now, with its buttons: not during a replay.
    @ViewBuilder private var live: some View {
        if !perf.runs.isEmpty {
            Divider()
            Text(L("Processes", "Prozesse")).font(.subheadline.weight(.semibold))
            let flagged = perf.runs.filter(\.flagged)
            ForEach(flagged + perf.runs.filter { !$0.flagged }.prefix(max(0, 8 - flagged.count))) { r in
                HStack {
                    Text((r.flagged ? "⚠︎ " : "") + r.line).font(.callout).lineLimit(1).truncationMode(.middle)
                        .accessibilityLabel((r.flagged ? L("Warning: ", "Warnung: ") : L("In use: ", "In Benutzung: ")) + r.line)
                    Spacer()
                    if perf.busy.contains("run:\(r.pid)") { ProgressView().controlSize(.small) }
                    // One in use says so on the button, and its row stands apart: a click ends it at once.
                    Button(r.stopTitle) { Task { await perf.stopRun(r) } }.controlSize(.small)
                        .disabled(perf.busy.contains("run:\(r.pid)")).tint(r.inUse ? .orange : nil)
                }
                .padding(.horizontal, 4).padding(.vertical, 2)
                .background(r.inUse ? Color.orange.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            }
        }
        let running = perf.docker.filter { $0.running > 0 }
        if !running.isEmpty || !perf.stopped.isEmpty {
            Divider()
            Text(L("Docker", "Docker")).font(.subheadline.weight(.semibold))
            ForEach(running) { d in
                HStack {
                    Text(Demo.mask(d.stack) + " – \(PerfText.gb(d.memMB))" + (d.active ? L(" (in use)", " (in Benutzung)") : L(" (idle)", " (ungenutzt)")))
                        .font(.callout).lineLimit(1)
                    Spacer()
                    if perf.busy.contains("stack:\(d.stack)") { ProgressView().controlSize(.small) }
                    // A stack in use says so on the button itself; "Wake" below brings a stopped one back.
                    Button(d.active ? L("Stop anyway", "Trotzdem stoppen") : L("Stop", "Stoppen")) { Task { await perf.act(d.stack, wake: false) } }
                        .controlSize(.small).disabled(d.always || perf.busy.contains("stack:\(d.stack)")).tint(d.active ? .orange : nil)
                }
            }
            ForEach(perf.stopped, id: \.self) { k in
                HStack {
                    Text(Demo.mask(k) + L(" (stopped)", " (gestoppt)")).font(.callout)
                    Spacer()
                    if perf.busy.contains("stack:\(k)") { ProgressView().controlSize(.small) }
                    Button(L("Wake", "Wecken")) { Task { await perf.act(k, wake: true) } }.controlSize(.small)
                        .disabled(perf.busy.contains("stack:\(k)"))
                }
            }
        }
        PerfMCPSection()
        if let m = perf.messageLine { Text(m).font(.caption).foregroundStyle(.secondary) }
        Divider()
        Text(L("Stopping keeps data. Hung and orphaned checks are stopped on their own every 5 minutes (deploys perf install).",
               "Beenden behält Daten. Hängende und verwaiste Prüfläufe werden alle 5 Minuten selbst beendet (deploys perf install)."))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// The first row of the panel and of the window: the level as shape and text, its reason, and how old it is.
struct PerfHeadline: View {
    @ObservedObject var perf: PerfMonitor
    var body: some View {
        let h = perf.health, why = h.reason ?? (perf.shown?.reasons ?? []).joined(separator: " · ")
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(nsImage: PerfShape.image(h))
                Text(PerfPillText.title(h, perf.shown)).font(.headline)
                Spacer()
                if let s = perf.shown {
                    TimelineView(.periodic(from: .now, by: 20)) { t in
                        Text(L("measured ", "gemessen ") + PerfPillText.age(s.time, now: perf.replay?.now ?? t.date)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !why.isEmpty { Text(why).font(.callout).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(why) }
        }
    }
}
