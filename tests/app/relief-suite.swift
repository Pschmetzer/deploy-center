// App tests: "Relieve the Mac" (Relief.swift). Called from tests/app/main.swift. No real process is stopped: the
// signals go to a fake that only records them.

import AppKit

/// Records every signal; start times and lstart come from a table the test fills.
final class FakeReliefSignals: ReliefSignals {
    var starts: [Int32: UInt64] = [:]
    var sent: [String] = []
    /// When set: whether this lock folder existed at each SIGSTOP.
    var lock: URL?
    var lockedAtStop: [Bool] = []
    func signal(_ pid: Int32, _ sig: Int32) -> Bool {
        guard starts[pid] != nil else { return false }
        if sig == SIGSTOP, let lock { lockedAtStop.append(FileManager.default.fileExists(atPath: lock.path)) }
        sent.append("\(sig == SIGSTOP ? "STOP" : (sig == SIGCONT ? "CONT" : "\(sig)")) \(pid)"); return true
    }
    func startTime(_ pid: Int32) -> UInt64? { starts[pid] }
    var lstartCalls = 0
    func lstart(_ pid: Int32) -> String? { lstartCalls += 1; return starts[pid].map { "Thu Dec 10 09:00:\($0 % 60) 2026" } }
}

@MainActor func suite_relief() {
    func dec<T: Decodable>(_ json: String, _ t: T.Type) -> T { try! JSONDecoder().decode(T.self, from: Data(json.utf8)) }
    func run(_ pid: Int, _ kind: String, mb: Int = 800) -> CheckRun {
        dec(#"{"pid":\#(pid),"class":"\#(kind)","verdict":"ok","reason":"","key":"example-\#(kind)","ageS":3600,"mb":\#(mb),"folder":null}"#, CheckRun.self)
    }
    func session(_ pid: Int, idle: Bool, cpu: Double, mb: Int) -> LocalClaudeSession {
        dec(#"{"pid":\#(pid),"sessionId":"s\#(pid)","cwd":"/tmp/example","title":"Example task \#(pid)","state":"idle","folder":"example","idleMin":90,"cpu":\#(cpu),"mb":\#(mb),"duplicate":false,"sameFolder":false,"burst":false,"burstExtra":false,"idle":\#(idle)}"#, LocalClaudeSession.self)
    }
    func app(_ id: String, mb: Int = 900, idle: Int = 60, front: Bool = false, path: String = "/Applications/X.app", pid: Int32 = 500) -> ReliefApp {
        ReliefApp(id: id, name: id, pid: pid, mb: mb, idleMin: idle, front: front, path: path)
    }

    // --- the trigger: load, memory, heat; not disk or old swap ---
    expect("relief: calm is not high", ReliefLoad(perCore: 0.4).high, false)
    expect("relief: load per core over the limit", ReliefLoad(perCore: 1.3).high, true)
    expect("relief: memory pressure", ReliefLoad(perCore: 0.2, memoryTight: true).high, true)
    expect("relief: thermal serious", ReliefLoad(perCore: 0.2, thermal: 2).high, true)
    expect("relief: thermal fair is not enough", ReliefLoad(perCore: 0.2, thermal: 1).high, false)
    expect("relief: reasons", ReliefLoad(perCore: 0.2, memoryTight: true, thermal: 3).reasons.count, 2)
    expect("relief: low needs clear room", ReliefLoad(perCore: 0.9).low, false)
    expect("relief: low", ReliefLoad(perCore: 0.5).low, true)

    // --- apps: idle, heavy, never the front one, system ones, the never list or Deploy Center ---
    var inp = ReliefInputs()
    inp.load = ReliefLoad(perCore: 0.3, memoryTight: true)
    inp.ownBundle = "app.example.self"
    inp.never = ["com.example.keep"]
    inp.apps = [app("com.example.chat", mb: 1200), app("com.example.front", front: true), app("com.example.fresh", idle: 3),
                app("com.example.small", mb: 80), app("com.apple.finder"), app("com.apple.dock"), app("com.example.keep"),
                app("app.example.self"), app("com.example.sys", path: "/System/Applications/Sys.app"),
                app("com.anthropic.claudefordesktop"), app("com.apple.Terminal")]
    expect("relief: only the idle heavy app", ReliefPlanner.plan(inp).map(\.target), ["com.example.chat"])
    expect("relief: app is quit, not paused", ReliefPlanner.plan(inp).first?.action.rawValue ?? "", "quitApp")
    // CPU counts for an app that is small but busy
    inp.apps = [app("com.example.small", mb: 80, pid: 700)]
    inp.procs = [ReliefProc(pid: 700, ppid: 1, cpu: 30, mb: 80, tty: "??", comm: "/Applications/Small.app/Contents/MacOS/Small"),
                 ReliefProc(pid: 701, ppid: 700, cpu: 15, mb: 40, tty: "??", comm: "helper")]
    expect("relief: busy small app counts with its tree CPU", ReliefPlanner.plan(inp).first?.cpu ?? 0, 45.0)

    // --- background trees: pause only safe classes without a terminal; MCP never ---
    inp = ReliefInputs()
    inp.load = ReliefLoad(perCore: 2.0)
    inp.runs = [run(10, "devserver"), run(20, "mcp"), run(30, "check"), run(40, "devserver"), run(50, "npmexec")]
    inp.sessions = [session(900, idle: false, cpu: 1, mb: 100)]
    inp.procs = [ReliefProc(pid: 10, ppid: 1, cpu: 40, mb: 800, tty: "??", comm: "node"),
                 ReliefProc(pid: 11, ppid: 10, cpu: 10, mb: 100, tty: "??", comm: "node"),
                 ReliefProc(pid: 20, ppid: 900, cpu: 5, mb: 800, tty: "??", comm: "node"),
                 ReliefProc(pid: 30, ppid: 900, cpu: 30, mb: 800, tty: "??", comm: "node"),
                 ReliefProc(pid: 40, ppid: 1, cpu: 20, mb: 800, tty: "ttys003", comm: "node"),
                 ReliefProc(pid: 50, ppid: 60, cpu: 1, mb: 800, tty: "??", comm: "npm"),
                 ReliefProc(pid: 60, ppid: 1, cpu: 0, mb: 50, tty: "??", comm: "/usr/local/bin/claude"),
                 ReliefProc(pid: 900, ppid: 1, cpu: 1, mb: 100, tty: "??", comm: "claude")]
    let bg = Dictionary(uniqueKeysWithValues: ReliefPlanner.plan(inp, limit: 10).map { ($0.target, $0.action.rawValue) })
    expect("relief: detached dev server is paused", bg["10"] ?? "", "pause")
    expect("relief: MCP server is never paused", bg["20"] ?? "", "stopRun")
    expect("relief: check under a session is not paused", bg["30"] ?? "", "stopRun")
    expect("relief: dev server with a terminal is not paused", bg["40"] ?? "", "stopRun")
    expect("relief: npm exec under claude is not paused", bg["50"] ?? "", "stopRun")
    expect("relief: busy CPU ranks the busiest tree first", ReliefPlanner.plan(inp).first?.target ?? "", "10")
    expect("relief: pause has quit as the second button", ReliefPlanner.plan(inp).first?.alternative?.rawValue ?? "", "stopRun")
    inp.listening = [11]
    let serving = ReliefPlanner.plan(inp, limit: 10).first { $0.target == "10" }
    expect("relief: a tree that listens is ended, not paused", serving?.action.rawValue ?? "", "stopRun")
    expect("relief: and it has no second button", serving?.alternative == nil, true)
    inp.listening = []
    inp.paused = ["10"]
    expect("relief: a paused tree is not offered again", ReliefPlanner.plan(inp, limit: 10).contains { $0.target == "10" }, false)
    inp.paused = []; inp.cooling = ["10"]
    expect("relief: nor one resumed a moment ago", ReliefPlanner.plan(inp, limit: 10).contains { $0.target == "10" }, false)

    // --- ranking follows the cause: memory pressure puts what frees memory first ---
    inp = ReliefInputs()
    inp.load = ReliefLoad(perCore: 0.3, memoryTight: true)
    inp.runs = [run(10, "devserver", mb: 3000)]
    inp.procs = [ReliefProc(pid: 10, ppid: 1, cpu: 60, mb: 3000, tty: "??", comm: "node")]
    inp.docker = [dec(#"{"stack":"example-db","kind":"compose","running":2,"total":2,"memMB":1500,"active":false,"always":false}"#, DockerStack.self),
                  dec(#"{"stack":"busy","kind":"compose","running":2,"total":2,"memMB":4000,"active":true,"always":false}"#, DockerStack.self)]
    expect("relief: memory pressure ranks stopping over pausing", ReliefPlanner.plan(inp).map(\.target), ["example-db", "10"])
    inp.load = ReliefLoad(perCore: 3)
    expect("relief: CPU load ranks the pause first", ReliefPlanner.plan(inp).map(\.target), ["10", "example-db"])

    // --- sessions: only the busiest idle one; paused without terminal, else only "End …" ---
    inp = ReliefInputs()
    inp.load = ReliefLoad(perCore: 2)
    inp.sessions = [session(100, idle: true, cpu: 2, mb: 600), session(200, idle: true, cpu: 25, mb: 700), session(300, idle: false, cpu: 90, mb: 900)]
    inp.procs = [ReliefProc(pid: 200, ppid: 1, cpu: 25, mb: 700, tty: "??", comm: "claude")]
    let ss = ReliefPlanner.plan(inp).filter { $0.kind == .session }
    expect("relief: one session, the busiest idle one", ss.map(\.target), ["200"])
    expect("relief: session without terminal is paused", ss.first?.action.rawValue ?? "", "pause")
    inp.listening = [200]
    expect("relief: a session that listens is only offered to end", ReliefPlanner.plan(inp).first { $0.kind == .session }?.action.rawValue ?? "", "endSession")
    inp.listening = []
    inp.procs = [ReliefProc(pid: 200, ppid: 1, cpu: 25, mb: 700, tty: "ttys001", comm: "claude")]
    expect("relief: session in a terminal is only offered to end", ReliefPlanner.plan(inp).first { $0.kind == .session }?.action.rawValue ?? "", "endSession")

    // --- system background work: a hint, no button ---
    let ps = ReliefPlanner.parsePS("  81     1  45.0 204800 ??       /System/Library/Frameworks/CoreServices.framework/Frameworks/Metadata.framework/Versions/A/Support/mds_stores\n 82 1 3.0 1024 ?? /usr/libexec/mdworker_shared\n 90 1 50.0 4096 ?? /System/Library/CoreServices/backupd.bundle/Contents/Resources/backupd\nbad line\n")
    expect("relief: ps parsed", ps.count, 3)
    let hints = ReliefPlanner.hints(ps)
    expect("relief: Spotlight and Time Machine hints", hints.map(\.name), ["Spotlight", "Time Machine"])
    expect("relief: hints have no action", hints.allSatisfy { $0.action == .hint }, true)
    expect("relief: hint CPU summed", hints.first?.cpu ?? 0, 48.0)
    expect("relief: a quiet Spotlight is no hint", ReliefPlanner.hints([ReliefProc(pid: 1, ppid: 0, cpu: 2, mb: 1, tty: "??", comm: "mds_stores")]).count, 0)
    expect("relief: tree root first", ReliefPlanner.tree(10, [ReliefProc(pid: 12, ppid: 11, cpu: 0, mb: 0, tty: "??", comm: "c"),
                                                            ReliefProc(pid: 11, ppid: 10, cpu: 0, mb: 0, tty: "??", comm: "b"),
                                                            ReliefProc(pid: 10, ppid: 1, cpu: 0, mb: 0, tty: "??", comm: "a")]), [10, 11, 12])

    // --- pausing with the fake: children first, resume root first, a reused pid is left alone ---
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("relief-\(UUID().uuidString)")
    let file = dir.appendingPathComponent("relief-paused.json")
    let fake = FakeReliefSignals()
    fake.starts = [10: 111, 11: 222, 12: 333]
    var ledger = PauseLedger(file: file, sig: fake)
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    let e = ledger.pause(target: "10", kind: .background, name: "example dev", mb: 800, pids: [10, 11, 12, 1], now: t0)
    expect("relief: paused children first, never pid 1", fake.sent, ["STOP 12", "STOP 11", "STOP 10"])
    expect("relief: deadline 30 min", (e?.deadline ?? 0) - t0.timeIntervalSince1970, 1800.0)
    expect("relief: the agent's fields are in the file", (try? String(contentsOf: file, encoding: .utf8)).map { $0.contains("\"lstart\"") && $0.contains("\"deadline\"") } ?? false, true)
    // Start times read beforehand (one ps, off the main actor): no ps per pid.
    let pre = FakeReliefSignals(); pre.starts = [50: 1, 51: 2]
    var preLedger = PauseLedger(file: nil, sig: pre)
    let pe = preLedger.pause(target: "50", kind: .background, name: "p", mb: 1, pids: [50, 51],
                             lstarts: [50: "Thu Dec 10 09:00:01 2026", 51: "Thu Dec 10 09:00:02 2026"], now: t0)
    expect("relief: given start times, no ps per pid", pre.lstartCalls, 0)
    expect("relief: given start times are stored", pe?.procs.map(\.lstart) ?? [], ["Thu Dec 10 09:00:01 2026", "Thu Dec 10 09:00:02 2026"])
    let parsed = SystemReliefSignals.parseLstarts("  50 Thu Dec 10  9:00:01 2026\n51 Thu Dec 10 09:00:02 2026\n")
    expect("relief: ps -o pid=,lstart= parsed", parsed.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" },
           ["50 Thu Dec 10 9:00:01 2026", "51 Thu Dec 10 09:00:02 2026"])
    expect("relief: the same target twice is not paused again", ledger.pause(target: "10", kind: .background, name: "x", mb: 1, pids: [10], now: t0) == nil, true)
    // a crash: a new ledger reads the file
    let reread = PauseLedger(file: file, sig: fake)
    expect("relief: the file survives a restart", reread.entries.map(\.target), ["10"])
    fake.starts[11] = 999   // pid 11 now belongs to another process
    fake.sent = []
    expect("relief: resumed count", ledger.resume("10", now: t0), 2)
    expect("relief: resume root first, the reused pid untouched", fake.sent, ["CONT 10", "CONT 12"])
    expect("relief: the file is gone when nothing is paused", FileManager.default.fileExists(atPath: file.path), false)
    expect("relief: resumed target cools down", ledger.cooling(now: t0.addingTimeInterval(60)), Set(["10"]))
    expect("relief: and is offered again after 30 min", ledger.cooling(now: t0.addingTimeInterval(1900)).isEmpty, true)

    // --- the file is shared with the agent: what it resumed drops out here too; a held lock pauses nothing ---
    fake.starts = [70: 7, 80: 8]
    var shared = PauseLedger(file: file, sig: fake)
    shared.pause(target: "70", kind: .background, name: "g", mb: 1, pids: [70], now: t0)
    try? FileManager.default.removeItem(at: file)   // the agent resumed it and removed the file
    fake.sent = []
    _ = shared.step(calm: false, now: t0.addingTimeInterval(60))
    expect("relief: resumed outside: dropped, not signalled again", "\(shared.entries.count) \(fake.sent)", "0 []")
    let lock = dir.appendingPathComponent("relief-paused.json.lock")
    try? FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true)
    expect("relief: lock held: nothing is paused", shared.pause(target: "80", kind: .background, name: "h", mb: 1, pids: [80], now: t0) == nil && fake.sent.isEmpty, true)
    try? FileManager.default.removeItem(at: lock)
    expect("relief: lock free: paused", shared.pause(target: "80", kind: .background, name: "h", mb: 1, pids: [80], now: t0) != nil, true)
    expect("relief: written before the signal", (PauseLedger.read(file) ?? []).map(\.target), ["80"])
    // `deploys perf resume` must not get between the write and the stop: the lock is held through every SIGSTOP.
    fake.starts[90] = 9; fake.starts[91] = 10
    fake.lock = lock
    shared.pause(target: "90", kind: .background, name: "i", mb: 1, pids: [90, 91], now: t0)
    expect("relief: lock held through the stops", fake.lockedAtStop, [true, true])
    expect("relief: and released after", FileManager.default.fileExists(atPath: lock.path), false)
    fake.lock = nil
    // An old lock is taken over only when its owner is gone, never from a live (perhaps suspended) owner.
    let fm = FileManager.default
    try? fm.createDirectory(at: lock, withIntermediateDirectories: true)
    let old = Date().addingTimeInterval(-600)
    try? Data("\(getpid())".utf8).write(to: lock.appendingPathComponent("pid"))
    try? fm.setAttributes([.modificationDate: old], ofItemAtPath: lock.path)
    expect("relief: old lock of a live owner is kept", ReliefLock.abandoned(lock), false)
    try? Data("99999999".utf8).write(to: lock.appendingPathComponent("pid"))
    try? fm.setAttributes([.modificationDate: old], ofItemAtPath: lock.path)
    expect("relief: old lock of a gone owner is taken over", ReliefLock.abandoned(lock), true)
    expect("relief: a fresh lock is never taken over", ReliefLock.abandoned(lock, now: old.addingTimeInterval(10)), false)
    try? fm.removeItem(at: lock)
    shared.resumeAll(now: t0)
    // An entry of a kind this version does not know stays in the file (the script resumes it); a broken file is not touched.
    try? Data(#"[{"target":"55","kind":"future","name":"x","mb":1,"at":1,"deadline":2,"procs":[]}]"#.utf8).write(to: file)
    fake.starts[95] = 11
    var mixed = PauseLedger(file: file, sig: fake)
    expect("relief: an unknown entry is not read", mixed.entries.count, 0)
    mixed.pause(target: "95", kind: .background, name: "k", mb: 1, pids: [95], now: t0)
    expect("relief: an unknown entry is written back", (try? String(contentsOf: file, encoding: .utf8))?.contains(#""future""#) ?? false, true)
    mixed.resumeAll(now: t0)
    expect("relief: and stays when the rest is resumed", FileManager.default.fileExists(atPath: file.path), true)
    try? Data("{broken".utf8).write(to: file)
    fake.starts[96] = 12; fake.sent = []
    var broken = PauseLedger(file: file, sig: fake)
    expect("relief: a broken file: nothing is paused", broken.pause(target: "96", kind: .background, name: "l", mb: 1, pids: [96], now: t0) == nil && fake.sent.isEmpty, true)
    expect("relief: and the file is left as it was", (try? String(contentsOf: file, encoding: .utf8)) ?? "nil", "{broken")
    try? FileManager.default.removeItem(at: file)

    // --- the step: past the deadline always, when calm one at a time, oldest first ---
    fake.starts = [10: 1, 20: 2, 30: 3]
    ledger = PauseLedger(file: nil, sig: fake)
    ledger.pause(target: "10", kind: .background, name: "a", mb: 1, pids: [10], now: t0)
    ledger.pause(target: "20", kind: .background, name: "b", mb: 1, pids: [20], now: t0.addingTimeInterval(60))
    ledger.pause(target: "30", kind: .session, name: "c", mb: 1, pids: [30], now: t0.addingTimeInterval(120))
    expect("relief: not calm, nothing due: nothing resumed", ledger.step(calm: false, now: t0.addingTimeInterval(300)), [String]())
    expect("relief: calm resumes only the oldest", ledger.step(calm: true, now: t0.addingTimeInterval(400)), ["a"])
    expect("relief: deadline resumes without calm", ledger.step(calm: false, now: t0.addingTimeInterval(1870)), ["b"])
    fake.starts[30] = nil   // quit meanwhile
    _ = ledger.step(calm: false, now: t0.addingTimeInterval(1880))
    expect("relief: entries whose processes are gone are dropped", ledger.entries.count, 0)
    fake.starts = [40: 4, 50: 5]
    ledger.pause(target: "40", kind: .background, name: "d", mb: 1, pids: [40], now: t0)
    ledger.pause(target: "50", kind: .background, name: "e", mb: 1, pids: [50], now: t0)
    expect("relief: resume all on quit", ledger.resumeAll(now: t0), 2)
    fake.starts = [:]
    expect("relief: nothing pausable, no entry", ledger.pause(target: "60", kind: .background, name: "f", mb: 1, pids: [60], now: t0) == nil, true)

    // --- calm timer ---
    var calm = CalmTimer(calmFor: 600)
    expect("relief: calm needs time", calm.feed(low: true, now: t0), false)
    expect("relief: calm after 10 min", calm.feed(low: true, now: t0.addingTimeInterval(600)), true)
    expect("relief: a busy reading starts over", calm.feed(low: false, now: t0.addingTimeInterval(610)), false)
    expect("relief: starts over", calm.feed(low: true, now: t0.addingTimeInterval(620)), false)

    // --- history: before at the action, after from the agent's minute samples ---
    let hfile = dir.appendingPathComponent("relief-history.json")
    var h = ReliefHistory(file: hfile)
    for i in 0..<55 { h.add(ReliefRecord(at: Double(i), action: .pause, kind: .background, name: "n\(i)", mb: 1, loadBefore: 1, freeBefore: nil)) }
    expect("relief: history keeps 50", h.records.count, 50)
    expect("relief: history survives a restart", ReliefHistory(file: hfile).records.first?.name ?? "", "n5")
    let rec = ReliefRecord(at: 1000, action: .quitApp, kind: .app, name: "Example Chat", mb: 900, loadBefore: 6.2, freeBefore: 8)
    let pts = [PerfHistoryPoint(t: 1100, lvl: "red", lpc: 6.0, swap: nil, free: 9, checks: nil, disk: nil),
               PerfHistoryPoint(t: 1200, lvl: "yellow", lpc: 3.1, swap: nil, free: 21, checks: nil, disk: nil)]
    expect("relief: effect from the sample 3 min later", (rec.effect(pts, now: Date(timeIntervalSince1970: 2000)).contains("3.1") || rec.effect(pts, now: Date(timeIntervalSince1970: 2000)).contains("3,1")) && rec.effect(pts, now: Date(timeIntervalSince1970: 2000)).contains("3 min"), true)
    expect("relief: effect shows free memory", rec.effect(pts, now: Date(timeIntervalSince1970: 2000)).contains("21 %"), true)
    expect("relief: measuring before the sample", rec.effect([], now: Date(timeIntervalSince1970: 1100)) == L("measuring …", "wird gemessen …"), true)
    let attrs = try? FileManager.default.attributesOfItem(atPath: hfile.path)
    expect("relief: history is private", (attrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0, 0o600)
    try? FileManager.default.removeItem(at: dir)

    // --- the never list lives in perf.json next to quitApps and survives a save ---
    var c = QuitAppsConfig(); c.neverSuggest = ["com.example.keep"]; c.neverQuitOnLoad = ["com.example.sender"]
    expect("relief: never list in the config", c.neverSuggest, ["com.example.keep"])
    let s = ReliefSuggestion(kind: .background, action: .pause, target: "1", name: "x", detail: "", mb: 1024, cpu: 35)
    expect("relief: pause says it frees CPU, not memory", s.frees.contains("35 % CPU") && s.action.freesMemory == false, true)
}
