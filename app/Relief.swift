// Deploy Center — "Relieve the Mac": when the Mac is overloaded, a short ranked list of what could be paused, quit or
// stopped, each with what it frees and one button. This file is the logic only (no AppKit, no main actor), so the tests
// run it with fakes; the panel, the clicks and the timer are app/ReliefView.swift. Nothing here acts on its own except
// resuming what the person paused: one tree a minute once the load has been low for a while, at the latest 30 minutes
// after the pause, and everything when Deploy Center quits or starts again after a crash. The launchd agent resumes
// past the 30 minutes too (lib/perfclean.sh, perf_relief_resume), so nothing stays frozen by accident.

import Foundation

/// The figures the trigger needs, from PerfStatus and the thermal state (0 nominal … 3 critical). Only load, memory
/// and heat count: free disk or swap left over from hours ago make the guard yellow, but pausing would not help.
struct ReliefLoad: Equatable {
    var perCore: Double
    var maxPerCore: Double = 1.0      // the guard's yellow limit (perf.json maxLoadPerCore)
    var memoryTight: Bool = false     // pressure at warn, swapping, little memory or swap free (lib/perf.sh)
    var freePct: Double? = nil
    var thermal: Int = 0

    init(perCore: Double, maxPerCore: Double = 1.0, memoryTight: Bool = false, freePct: Double? = nil, thermal: Int = 0) {
        self.perCore = perCore; self.maxPerCore = maxPerCore; self.memoryTight = memoryTight; self.freePct = freePct; self.thermal = thermal
    }

    /// Without the agent the status has no limits: then perf.json's maxLoadPerCore (`configured`), else 1.0.
    init(_ s: PerfStatus, thermal: Int, configured: Double? = nil) {
        self.init(perCore: s.load.perCore, maxPerCore: s.limits?.maxLoadPerCore ?? configured ?? 1.0, memoryTight: s.memoryTight ?? false,
                  freePct: s.memory?.freePct, thermal: thermal)
    }

    var cpuHigh: Bool { perCore >= maxPerCore || thermal >= 2 }
    var high: Bool { cpuHigh || memoryTight }
    /// Calm enough to resume what was paused: no pressure, not hot, and well under the load limit.
    var low: Bool { !memoryTight && thermal < 2 && perCore < maxPerCore * 0.8 }

    /// Why the Mac counts as overloaded now; empty when it does not.
    var reasons: [String] {
        var r: [String] = []
        if perCore >= maxPerCore { r.append(L("CPU load \(decimal(perCore)) per core", "CPU-Last \(decimal(perCore)) pro Kern")) }
        if memoryTight { r.append(L("memory pressure or swapping", "Speicherdruck oder Auslagern")) }
        if thermal >= 2 { r.append(thermal >= 3 ? L("thermal state critical", "Temperatur kritisch") : L("thermal state serious", "Temperatur ernst")) }
        return r
    }
}

/// What a suggestion's button does.
enum ReliefAction: String, Codable, Equatable {
    case quitApp, pause, stopRun, stopDocker, endSession, hint
    var title: String {
        switch self {
        case .quitApp, .stopRun: return L("Quit", "Beenden")
        case .pause: return L("Pause", "Pausieren")
        case .stopDocker: return L("Stop", "Stoppen")
        case .endSession: return L("End …", "Beenden …")
        case .hint: return ""
        }
    }
    var verb: String {
        switch self {
        case .quitApp: return L("asked to quit", "zum Beenden aufgefordert")
        case .stopRun, .endSession: return L("quit", "beendet")
        case .pause: return L("paused", "pausiert")
        case .stopDocker: return L("stopped", "gestoppt")
        case .hint: return ""
        }
    }
    /// Quitting and stopping free memory; a pause only CPU (its memory can be compressed or swapped out, not freed).
    var freesMemory: Bool { self == .quitApp || self == .stopRun || self == .stopDocker || self == .endSession }
}

enum ReliefKind: String, Codable, Equatable { case app, background, docker, session, system }

/// One line in the list. `target` is what the action needs: a bundle id, a pid, a stack name.
struct ReliefSuggestion: Identifiable, Equatable {
    let kind: ReliefKind
    let action: ReliefAction
    let target: String
    let name: String
    let detail: String
    let mb: Int
    let cpu: Double
    /// A second button: a paused background process can also be quit (deploys perf reap --pid).
    var alternative: ReliefAction? = nil
    var id: String { kind.rawValue + ":" + target }

    /// "frees about 1.2 GB · 35 % CPU"; for a pause "frees 35 % CPU, 1.2 GB can be swapped out".
    var frees: String {
        let cpuText = cpu >= 1 ? String(format: "%.0f %% CPU", cpu) : ""
        switch action {
        case .pause:
            let c = cpuText.isEmpty ? "CPU" : cpuText
            return L("frees \(c), \(PerfText.gb(mb)) can be swapped out", "gibt \(c) frei, \(PerfText.gb(mb)) können ausgelagert werden")
        case .hint:
            return cpuText.isEmpty ? PerfText.gb(mb) : cpuText
        default:
            let m = L("frees about \(PerfText.gb(mb))", "gibt etwa \(PerfText.gb(mb)) frei")
            return cpuText.isEmpty ? m : m + " · " + cpuText
        }
    }
}

/// A running GUI app as the planner sees it (AppQuitter's list; CPU from one ps).
struct ReliefApp: Equatable {
    let id: String; let name: String; let pid: Int32; let mb: Int; let idleMin: Int; let front: Bool; let path: String
}

/// One line of `ps -axo pid=,ppid=,pcpu=,rss=,tty=,comm=`.
struct ReliefProc: Equatable {
    let pid: Int32; let ppid: Int32; let cpu: Double; let mb: Int; let tty: String; let comm: String
    /// No controlling terminal: "??" on macOS, "?" on Linux.
    var detached: Bool { tty.allSatisfy { $0 == "?" } }
}

/// Everything the planner looks at. Built from the monitors in the app, by hand in the tests.
struct ReliefInputs {
    var load = ReliefLoad(perCore: 0)
    var apps: [ReliefApp] = []
    var runs: [CheckRun] = []
    var docker: [DockerStack] = []
    var sessions: [LocalClaudeSession] = []
    var procs: [ReliefProc] = []
    /// pids that hold a listening TCP port: their trees are offered to end, not to pause.
    var listening: Set<Int32> = []
    var never: Set<String> = []
    /// Targets paused now, and those resumed less than 30 minutes ago (not offered again so soon).
    var paused: Set<String> = []
    var cooling: Set<String> = []
    var appIdleMin = 15
    var ownBundle = ""
}

enum ReliefPlanner {
    /// Apps never offered, whatever the list says: the ones the app quitter never quits (Claude, terminals, Xcode,
    /// Finder, the Dock, system UI), Deploy Center itself, everything that ships inside macOS, and the "never" list.
    static func appAllowed(_ a: ReliefApp, _ inp: ReliefInputs) -> Bool {
        QuitApps.allowed(a.id) && a.id != inp.ownBundle && !inp.never.contains(a.id)
            && !a.path.hasPrefix("/System/") && !a.path.hasPrefix("/Library/") && !a.path.contains("/CoreServices/")
    }

    /// Is a Claude Code session above this process? Then a pause would only run into the Bash tool's time limit.
    static func underSession(_ pid: Int32, _ procs: [ReliefProc], sessions: Set<Int32>) -> Bool {
        var parent: [Int32: Int32] = [:], comm: [Int32: String] = [:]
        for p in procs { parent[p.pid] = p.ppid; comm[p.pid] = p.comm }
        var q = parent[pid] ?? 0, hops = 0
        while q > 1 && hops < 40 {
            if sessions.contains(q) || (comm[q].map { ($0 as NSString).lastPathComponent == "claude" } ?? false) { return true }
            q = parent[q] ?? 0; hops += 1
        }
        return false
    }

    /// Can this background tree be paused? Dev servers and test browsers; checks and npm exec helpers only without a
    /// live session above them. Never an MCP server (the session calling it would hang), never anything with a
    /// terminal (the shell takes the terminal back and the job stays stopped) or with a listening port.
    static func pausable(_ r: CheckRun, _ inp: ReliefInputs) -> Bool {
        let pid = Int32(r.pid)
        guard let p = inp.procs.first(where: { $0.pid == pid }), p.detached,
              !hasListener(tree(pid, inp.procs), listening: inp.listening) else { return false }
        switch r.kind {
        case "devserver", "testbrowser": return true
        case "check", "npmexec": return !underSession(pid, inp.procs, sessions: Set(inp.sessions.map { Int32($0.pid) }))
        default: return false
        }
    }

    /// The order: what helps against what is wrong. Under memory pressure what frees memory, when the CPU is busy or
    /// hot what frees CPU; a pause frees no memory.
    static func score(_ s: ReliefSuggestion, _ load: ReliefLoad) -> Double {
        let mem = s.action.freesMemory ? Double(s.mb) : 0
        switch (load.memoryTight, load.cpuHigh) {
        case (true, false): return mem + s.cpu
        case (false, true): return s.cpu * 100 + mem / 100
        default: return mem + s.cpu * 40
        }
    }

    /// The suggestions, best first, at most `limit` with a button, then the system hints.
    static func plan(_ inp: ReliefInputs, limit: Int = 6) -> [ReliefSuggestion] {
        var out: [ReliefSuggestion] = []
        let skip = inp.paused.union(inp.cooling)
        for a in inp.apps where !a.front && a.idleMin >= inp.appIdleMin && appAllowed(a, inp) {
            let cpu = treeCPU(a.pid, inp.procs)
            guard a.mb >= 300 || cpu >= 10 else { continue }
            out.append(ReliefSuggestion(kind: .app, action: .quitApp, target: a.id, name: a.name,
                                        detail: L("not in front for \(LocalSessionsText.age(a.idleMin))", "seit \(LocalSessionsText.age(a.idleMin)) nicht im Vordergrund"),
                                        mb: a.mb, cpu: cpu))
        }
        for r in inp.runs where !skip.contains(String(r.pid)) {
            let cpu = treeCPU(Int32(r.pid), inp.procs)
            guard r.mb >= 100 || cpu >= 10 else { continue }
            let canPause = pausable(r, inp)
            out.append(ReliefSuggestion(kind: .background, action: canPause ? .pause : .stopRun, target: String(r.pid), name: r.key,
                                        detail: "\(r.kind) · \(r.ageS / 60) min" + (r.flagged ? " · " + r.verdictText : ""),
                                        mb: r.mb, cpu: cpu, alternative: canPause ? .stopRun : nil))
        }
        for d in inp.docker where d.running > 0 && !d.active && !d.always {
            out.append(ReliefSuggestion(kind: .docker, action: .stopDocker, target: d.stack, name: d.stack,
                                        detail: L("Docker, idle", "Docker, ungenutzt"), mb: d.memMB, cpu: 0))
        }
        // Of the Claude Code sessions only the busiest idle one: it waits for you. Paused when it has no terminal (the
        // Claude app's sessions), else only offered to end, with the existing confirmation.
        if let s = inp.sessions.filter({ $0.idle && !skip.contains(String($0.pid)) }).max(by: { ($0.cpu, $0.mb) < ($1.cpu, $1.mb) }),
           s.cpu >= 5 || s.mb >= 500 {
            let detached = inp.procs.first(where: { $0.pid == Int32(s.pid) })?.detached ?? false
            let canPause = detached && !hasListener(tree(Int32(s.pid), inp.procs), listening: inp.listening)
            out.append(ReliefSuggestion(kind: .session, action: canPause ? .pause : .endSession, target: String(s.pid), name: LocalSessionsText.name(s),
                                        detail: L("Claude Code session, waiting for \(LocalSessionsText.age(s.idleMin))", "Claude-Code-Sitzung, wartet seit \(LocalSessionsText.age(s.idleMin))"),
                                        mb: s.mb, cpu: s.cpu))
        }
        out.sort { (score($0, inp.load), $0.id) > (score($1, inp.load), $1.id) }
        return Array(out.prefix(limit)) + hints(inp.procs)
    }

    /// System background work worth knowing about: only a hint with what the person can do, nothing needs admin rights.
    static func systemWork() -> [(match: [String], name: String, tip: String)] {
        [(["mds_stores", "mds", "mdworker", "mdworker_shared"], "Spotlight",
          L("Indexing after updates or big copies; it ends on its own. Exclude build and node_modules folders in System Settings → Spotlight → Search Privacy.",
            "Indiziert nach Updates oder großen Kopien; hört von selbst auf. Build- und node_modules-Ordner in Systemeinstellungen → Spotlight → Suchschutz ausnehmen.")),
         (["backupd", "backupd-helper"], "Time Machine",
          L("A backup is running. Skip it in the Time Machine menu, or let it finish.",
            "Ein Backup läuft. Im Time-Machine-Menü überspringen oder fertig laufen lassen.")),
         (["photoanalysisd", "mediaanalysisd"], L("Photo analysis", "Foto-Analyse"),
          L("Runs while the Mac seems idle and pauses as soon as you work; nothing to do.",
            "Läuft, wenn der Mac untätig wirkt, und pausiert, sobald du arbeitest; nichts zu tun.")),
         (["softwareupdated", "nsurlsessiond"], L("Downloads and updates", "Downloads und Updates"),
          L("Background downloads (updates, iCloud). Let them finish, or install updates later.",
            "Hintergrund-Downloads (Updates, iCloud). Fertig laufen lassen oder Updates später installieren.")),
         (["bird", "cloudd", "fileproviderd"], "iCloud Drive",
          L("Syncing files. Pause the sync in the Finder sidebar, or let it finish.",
            "Synchronisiert Dateien. Den Sync in der Finder-Seitenleiste pausieren oder fertig laufen lassen."))]
    }

    static func hints(_ procs: [ReliefProc], minCPU: Double = 20) -> [ReliefSuggestion] {
        systemWork().compactMap { w in
            let hit = procs.filter { p in w.match.contains((p.comm as NSString).lastPathComponent) }
            let cpu = hit.reduce(0) { $0 + $1.cpu }
            guard cpu >= minCPU else { return nil }
            return ReliefSuggestion(kind: .system, action: .hint, target: w.name, name: w.name, detail: w.tip,
                                    mb: hit.reduce(0) { $0 + $1.mb }, cpu: cpu)
        }
    }

    /// `ps -axo pid=,ppid=,pcpu=,rss=,tty=,comm=` → processes (rss in KB; comm may hold spaces).
    static func parsePS(_ text: String) -> [ReliefProc] {
        text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            guard f.count == 6, let pid = Int32(f[0]), let pp = Int32(f[1]), let c = Double(f[2]), let r = Int(f[3]) else { return nil }
            return ReliefProc(pid: pid, ppid: pp, cpu: c, mb: r / 1024, tty: String(f[4]), comm: f[5].trimmingCharacters(in: .whitespaces))
        }
    }

    /// A process and everything below it (from one ps), root first, at most 256.
    static func tree(_ root: Int32, _ procs: [ReliefProc]) -> [Int32] {
        var kids: [Int32: [Int32]] = [:]
        for p in procs { kids[p.ppid, default: []].append(p.pid) }
        var out: [Int32] = [], seen = Set<Int32>(), next = [root]
        while !next.isEmpty, out.count < 256 {
            let p = next.removeFirst()
            guard seen.insert(p).inserted else { continue }
            out.append(p); next += kids[p] ?? []
        }
        return out
    }

    /// pids from `lsof -nP -iTCP -sTCP:LISTEN -Fp` (one `p<pid>` line each): processes that accept connections.
    static func listeningPids(_ lsofF: String) -> Set<Int32> {
        Set(lsofF.split(separator: "\n").compactMap { $0.hasPrefix("p") ? Int32($0.dropFirst()) : nil })
    }

    /// A tree that holds a listening port serves somebody: never paused.
    static func hasListener(_ tree: [Int32], listening: Set<Int32>) -> Bool { tree.contains { listening.contains($0) } }

    static func treeCPU(_ root: Int32, _ procs: [ReliefProc]) -> Double {
        guard root > 0 else { return 0 }
        let t = Set(tree(root, procs))
        return procs.filter { t.contains($0.pid) }.reduce(0) { $0 + $1.cpu }
    }
}

// MARK: - Pausing

/// kill, the start time and `ps -o lstart=`, so the tests can use a fake: no real process is stopped in a test.
protocol ReliefSignals {
    func signal(_ pid: Int32, _ sig: Int32) -> Bool
    func startTime(_ pid: Int32) -> UInt64?
    /// `ps -o lstart=` with single spaces, as lib/perfclean.sh compares it.
    func lstart(_ pid: Int32) -> String?
}

/// One paused tree: every process with its start time, so a pid the system gave to another process meanwhile is never
/// touched. perf/relief-paused.json holds a list of these; lib/perfclean.sh reads pid, lstart and deadline.
struct PausedEntry: Codable, Equatable, Identifiable {
    struct Proc: Codable, Equatable { let pid: Int32; let start: UInt64; let lstart: String }
    let target: String
    let kind: ReliefKind
    let name: String
    let mb: Int
    let at: Double
    let deadline: Double
    let procs: [Proc]
    var id: String { target }
}

struct PauseLedger {
    static let limit: TimeInterval = 1800
    var entries: [PausedEntry] = []
    /// Resumed when, per target: not offered again for 30 minutes.
    var resumed: [String: Date] = [:]
    let file: URL?
    let sig: ReliefSignals
    /// The targets in the file at the last read or write: one missing later was resumed outside the app (the agent or
    /// `deploys perf resume`) and is dropped here too.
    private var known: Set<String> = []

    init(file: URL?, sig: ReliefSignals) {
        self.file = file; self.sig = sig
        if let file { entries = Self.read(file) ?? []; known = Set(entries.map(\.target)) }
    }

    /// The entries this version can read, one by one: an entry it does not know (a kind of a newer script) no longer
    /// empties the list. Nil when the file is there but no list can be read from it; [] when there is no file.
    static func read(_ file: URL) -> [PausedEntry]? {
        guard let d = try? Data(contentsOf: file) else { return FileManager.default.fileExists(atPath: file.path) ? nil : [] }
        return (try? JSONDecoder().decode([Lossy<PausedEntry>].self, from: d))?.compactMap(\.value)
    }

    /// The elements of the file this version cannot read, as they are: written back with the rest, so the script can
    /// still resume what they stopped.
    static func unreadable(_ file: URL) -> [Any] {
        guard let d = try? Data(contentsOf: file), let all = try? JSONSerialization.jsonObject(with: d) as? [Any],
              let l = try? JSONDecoder().decode([Lossy<PausedEntry>].self, from: d), l.count == all.count else { return [] }
        return zip(all, l).filter { $0.1.value == nil }.map(\.0)
    }

    func cooling(now: Date = Date()) -> Set<String> { Set(resumed.filter { now.timeIntervalSince($0.value) < Self.limit }.keys) }

    /// SIGSTOP for the tree, children first; only processes whose start time is known, never Deploy Center or launchd.
    /// The entry is written before the first signal: if that fails nothing is paused, so a crash can never leave a
    /// stopped process without a record. Nil when nothing could be paused.
    @discardableResult
    /// `lstarts`: start times read beforehand, off the main actor (`SystemReliefSignals.lstarts`); a pid missing
    /// there is asked one by one.
    mutating func pause(target: String, kind: ReliefKind, name: String, mb: Int, pids: [Int32], lstarts: [Int32: String] = [:],
                        now: Date = Date()) -> PausedEntry? {
        guard !entries.contains(where: { $0.target == target }) else { return nil }
        let own = Int32(ProcessInfo.processInfo.processIdentifier)
        var procs: [PausedEntry.Proc] = []
        for pid in pids.reversed() where pid > 1 && pid != own {
            guard let t = sig.startTime(pid), let ls = lstarts[pid] ?? sig.lstart(pid) else { continue }
            procs.append(.init(pid: pid, start: t, lstart: ls))
        }
        guard !procs.isEmpty else { return nil }
        let at = now.timeIntervalSince1970
        let e = PausedEntry(target: target, kind: kind, name: name, mb: mb, at: at, deadline: at + Self.limit, procs: procs.reversed())
        // The lock is held from the write through the last SIGSTOP, so `deploys perf resume` cannot drop the entry in between.
        var lock: URL?
        if let file {
            guard let l = ReliefLock.acquire(file) else { return nil }
            lock = l
        }
        defer { if let lock { ReliefLock.release(lock) } }
        entries.append(e)
        guard syncLocked(write: true) else { entries.removeAll { $0.target == target }; return nil }
        var stopped = 0
        for p in procs where sig.signal(p.pid, SIGSTOP) { stopped += 1 }
        guard stopped > 0 else { entries.removeAll { $0.target == target }; syncLocked(write: true); return nil }
        return e
    }

    /// SIGCONT for one entry, root first; a process whose start time changed is another one and is skipped.
    /// Returns how many were resumed.
    @discardableResult
    mutating func resume(_ target: String, now: Date = Date()) -> Int {
        guard let i = entries.firstIndex(where: { $0.target == target }) else { return 0 }
        var n = 0
        for p in entries[i].procs where sig.startTime(p.pid) == p.start {
            if sig.signal(p.pid, SIGCONT) { n += 1 }
        }
        entries.remove(at: i); resumed[target] = now; sync(write: true)
        return n
    }

    @discardableResult
    mutating func resumeAll(now: Date = Date()) -> Int { entries.map(\.target).reduce(0) { $0 + resume($1, now: now) } }

    /// Once a minute: what was resumed outside drops out, every entry past its deadline is resumed, and when `calm`
    /// the oldest one too (one at a time, so the Mac does not fall straight back into red). Returns the names resumed.
    mutating func step(calm: Bool, now: Date = Date()) -> [String] {
        sync(write: false)
        var names: [String] = []
        for e in entries where e.deadline <= now.timeIntervalSince1970 { resume(e.target, now: now); names.append(e.name) }
        if calm, let e = entries.min(by: { $0.at < $1.at }) { resume(e.target, now: now); names.append(e.name) }
        // Entries whose processes are all gone (quit meanwhile) are dropped.
        let alive = entries.filter { e in e.procs.contains { sig.startTime($0.pid) == $0.start } }
        if alive != entries { entries = alive; sync(write: true) }
        return names
    }

    /// Under the lock shared with lib/perfclean.sh: drop what was resumed outside, then (with `write`, or when
    /// something dropped out) write the list. False when it could not be written.
    @discardableResult
    private mutating func sync(write: Bool) -> Bool {
        guard let file else { return true }
        guard let lock = ReliefLock.acquire(file) else { return false }
        defer { ReliefLock.release(lock) }
        return syncLocked(write: write)
    }

    /// The same, for a caller that holds the lock already.
    @discardableResult
    private mutating func syncLocked(write: Bool) -> Bool {
        guard let file else { return true }
        // A file that cannot be read is left as it is: it may hold processes that are stopped, and deleting or
        // overwriting it would leave them stopped for good. Nothing is paused or dropped until it reads again.
        guard let onDisk = Self.read(file) else { return false }
        let others = Self.unreadable(file)
        let gone = known.subtracting(onDisk.map(\.target))
        if !gone.isEmpty { entries.removeAll { gone.contains($0.target) } }
        var ok = true
        if write || !gone.isEmpty {
            if entries.isEmpty && others.isEmpty { try? FileManager.default.removeItem(at: file) }
            else if let d = try? JSONEncoder().encode(entries), let mine = try? JSONSerialization.jsonObject(with: d) as? [Any],
                    let out = try? JSONSerialization.data(withJSONObject: mine + others) {
                do { try PrivateFile.write(out, to: file) } catch { ok = false }
            }
            else { ok = false }
        }
        if ok { known = Set(entries.map(\.target)) }
        return ok
    }
}

/// perf/relief-paused.json.lock, a folder (mkdir is atomic) with the owner's pid in it, shared with lib/perfclean.sh.
/// A lock is taken over only when it is older than a minute and its owner is gone: never while the owner lives, even
/// when it was suspended in the middle.
enum ReliefLock {
    static func acquire(_ file: URL, tries: Int = 80) -> URL? {
        let fm = FileManager.default
        let dir = file.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = dir.appendingPathComponent(file.lastPathComponent + ".lock")
        for _ in 0..<tries {
            if (try? fm.createDirectory(at: lock, withIntermediateDirectories: false)) != nil {
                try? Data("\(getpid())\n".utf8).write(to: lock.appendingPathComponent("pid"))
                return lock
            }
            if abandoned(lock) { try? fm.removeItem(at: lock); continue }
            usleep(25_000)
        }
        return nil
    }

    /// Older than a minute and its owner gone (no pid file, or no such process).
    static func abandoned(_ lock: URL, now: Date = Date()) -> Bool {
        guard let m = (try? FileManager.default.attributesOfItem(atPath: lock.path))?[.modificationDate] as? Date,
              now.timeIntervalSince(m) > 60 else { return false }
        let text = (try? String(contentsOf: lock.appendingPathComponent("pid"), encoding: .utf8)) ?? ""
        guard let owner = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), owner > 0 else { return true }
        return kill(owner, 0) != 0 && errno == ESRCH
    }
    static func release(_ lock: URL) { try? FileManager.default.removeItem(at: lock) }
}

/// When to resume on its own: after the load has been low for `calmFor` seconds in a row.
struct CalmTimer {
    var calmFor: TimeInterval = 600
    private(set) var since: Date?
    /// Feed every reading; true while it has been low long enough.
    mutating func feed(low: Bool, now: Date = Date()) -> Bool {
        guard low else { since = nil; return false }
        let s = since ?? now
        since = s
        return now.timeIntervalSince(s) >= calmFor
    }
}

// MARK: - History

/// What was done, with the load and free memory just before. The figures after come from the agent's
/// perf/history.jsonl when the list is drawn: nothing is lost when the app quits in between.
struct ReliefRecord: Codable, Equatable, Identifiable {
    let at: Double
    let action: ReliefAction
    let kind: ReliefKind
    let name: String
    let mb: Int
    let loadBefore: Double
    let freeBefore: Double?
    /// Measured again 30 seconds later (ReliefCenter); missing when the app quit before, and from older records.
    var loadSoon: Double? = nil
    var freeSoon: Double? = nil
    var soonAt: Double? = nil
    var id: String { "\(at)-\(kind.rawValue)-\(name)" }

    /// "load 6.2 → 4.0 after 30 s · free memory 8 % → 21 %", nil until it was measured again.
    var soon: String? {
        guard let l = loadSoon, let t = soonAt else { return nil }
        let s = Int((t - at).rounded())
        return L("load \(decimal(loadBefore)) → \(decimal(l)) after \(s) s", "Last \(decimal(loadBefore)) → \(decimal(l)) nach \(s) s") + Self.memory(freeBefore, freeSoon)
    }
    private static func memory(_ before: Double?, _ after: Double?) -> String {
        guard let b = before, let a = after else { return "" }
        return L(" · free memory \(Int(b)) % → \(Int(a)) %", " · freier Speicher \(Int(b)) % → \(Int(a)) %")
    }

    /// "load 6.2 → 3.1 after 3 min · free memory 8 % → 21 %": what happened afterwards, not proof of the cause. Until
    /// the history has that minute, the figures of 30 seconds later.
    func effect(_ points: [PerfHistoryPoint], now: Date = Date()) -> String {
        let t = Int(at) + 180
        guard let p = points.filter({ $0.t >= t && $0.t <= t + 120 }).min(by: { $0.t < $1.t }), let la = p.lpc else {
            if let soon { return soon }
            return now.timeIntervalSince1970 - at < 360 ? L("measuring …", "wird gemessen …") : L("no figures (agent not running)", "keine Werte (Agent läuft nicht)")
        }
        let mins = (p.t - Int(at)) / 60
        // In the app's language: "6,2" in German.
        let n = { (v: Double) in v.formatted(.number.precision(.fractionLength(1)).locale(uiLocale)) }
        return L("load \(n(loadBefore)) → \(n(la)) after \(mins) min",
                  "Last \(n(loadBefore)) → \(n(la)) nach \(mins) min") + Self.memory(freeBefore, p.free)
    }
}

/// perf/relief-history.json: the last 50 records, readable by this user only, never sent anywhere.
struct ReliefHistory {
    static let keep = 50
    var records: [ReliefRecord] = []
    let file: URL?

    init(file: URL?) {
        self.file = file
        // One by one: a record that does not read is dropped alone, not the whole history (the next add would overwrite it).
        if let file, let d = try? Data(contentsOf: file), let r = try? JSONDecoder().decode([Lossy<ReliefRecord>].self, from: d) { records = r.compactMap(\.value) }
    }

    mutating func add(_ r: ReliefRecord) {
        records.append(r)
        if records.count > Self.keep { records.removeFirst(records.count - Self.keep) }
        save()
    }

    /// The reading 30 seconds later, for every record of the last two minutes that has none yet (several lines of one
    /// "Relieve now" share it). A reading older than 20 seconds after the action says nothing about it.
    mutating func measured(load: Double, free: Double?, at t: Double) {
        var any = false
        for i in records.indices where records[i].loadSoon == nil && t - records[i].at >= 20 && t - records[i].at <= 120 {
            records[i].loadSoon = load; records[i].freeSoon = free; records[i].soonAt = t; any = true
        }
        if any { save() }
    }

    private func save() {
        guard let file, let d = try? JSONEncoder().encode(records) else { return }
        try? PrivateFile.write(d, to: file)
    }
}

/// perf/history.jsonl lines in a time range (the effect lookup reads the last 2 days at most).
enum ReliefHistoryPoints {
    static func load(_ file: URL, since: Int) -> [PerfHistoryPoint] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        return text.split(separator: "\n").suffix(2880).compactMap { try? dec.decode(PerfHistoryPoint.self, from: Data($0.utf8)) }.filter { $0.t >= since }
    }
}
