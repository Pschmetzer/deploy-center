// Tests for the disk / relief / sessions / scheduled-task fixes of DC-core-d1.

import Foundation

@MainActor func suite_core_d1() {
    // Relief: a tree with a listening port is never paused.
    let l = ReliefPlanner.listeningPids("p100\nf5\np200\nf7\n")
    expect("d1 listeningPids", l.sorted(), [100, 200])
    expect("d1 hasListener yes", ReliefPlanner.hasListener([5, 200], listening: l), true)
    expect("d1 hasListener no", ReliefPlanner.hasListener([5, 6], listening: l), false)
    expect("d1 listeningPids empty", ReliefPlanner.listeningPids("").isEmpty, true)

    // Session labels/pins: gone only after two answers and 24 h.
    var m = MissingTracker()
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    expect("d1 missing 1st", m.update(known: ["a"], live: [], now: t0), [])
    expect("d1 missing 2nd, too young", m.update(known: ["a"], live: [], now: t0.addingTimeInterval(60)), [])
    expect("d1 back again resets", m.update(known: ["a"], live: ["a"], now: t0.addingTimeInterval(120)), [])
    expect("d1 missing after reset", m.update(known: ["a"], live: [], now: t0.addingTimeInterval(200_000)), [])
    expect("d1 missing 24 h", m.update(known: ["a"], live: [], now: t0.addingTimeInterval(200_000 + 90_000)), ["a"])

    // sendAll summary
    expect("d1 sendAll ok", SessionControlText.sendAllSummary(total: 2, failed: []).contains("2"), true)
    let f = SessionControlText.sendAllSummary(total: 4, failed: [(folder: "shop", reason: "timeout")])
    expect("d1 sendAll partial", f.contains("3") && f.contains("4") && f.contains("shop (timeout)"), true)
    suite_core_d1_clean()
    suite_core_d1_disk()
    suite_core_d1_dupes()
    suite_core_d1_tasks()
    suite_core_d1_cooling()
}

@MainActor func suite_core_d1_clean() {
    let a = CleanReport.Item(kind: "worktree", kb: 5, repo: "/x/shop", path: "/x/shop-wt/a b", what: "feat")
    let b = CleanReport.Item(kind: "build", kb: 5, repo: "/x/shop", path: "/x/shop-wt/a b", what: "node_modules")
    expect("d1 clean worktrees only", CleanBackup.worktrees([a, b, a]).count, 1)
    expect("d1 clean env files", CleanBackup.envFiles(in: [".env", ".env.local", ".envrc", "env.txt", ".env.example", "src"]), [".env", ".env.example", ".env.local"])
    // What was confirmed: a folder shown as build output must not come back as the whole worktree.
    expect("d1 clean: same path, other kind, is another list", CleanReport.same([a], [b]), false)
    expect("d1 clean: order does not matter", CleanReport.same([a, b], [b, a]), true)
    expect("d1 clean: confirmed list", CleanReport.confirmedList([b]), "build\t/x/shop-wt/a b\tnode_modules")
    expect("d1 clean folder name", CleanBackup.folderName(a), "shop-a_b")
    // Why deleting failed survives the new look, which starts with no error.
    expect("d1 clean: the failed delete stays on screen", DiskCleanView.errorToShow(deleting: "no answer", looking: nil) ?? "nil", "no answer")
    // Exit 1 after a partly done delete: the report on stdout still counts.
    let half = Data("""
    {
      "deleted": true, "freeGB": 12, "freedKB": 2048, "failed": 1,
      "items": [{"kind":"build","kb":5,"repo":"/x/shop","path":"/x/a } \\\" {","what":"dist"}]
    }
    {"error":"Exit code 1","exit":1}
    """.utf8)
    let report = PartialReport.first(CleanReport.self, in: half)
    expect("d1 partial: the report is read", [report?.freedKB ?? -1, report?.failed ?? -1], [2048, 1])
    expect("d1 partial: an error alone is no report", PartialReport.first(CleanReport.self, in: Data(#"{"error":"no"}"#.utf8)) == nil, true)
    expect("d1 partial: idle apply", PartialReport.first(DiskIdleApplied.self, in: Data(#"{"moved":true,"count":2,"failed":1,"movedKB":7}"#.utf8))?.failed ?? -1, 1)
    expect("d1 clean: else what the look said", DiskCleanView.errorToShow(deleting: nil, looking: "offline") ?? "nil", "offline")
}

@MainActor func suite_core_d1_disk() {
    expect("d1 level big disk 41 GB ok", DiskRules.level(freeGB: 50, totalGB: 256, daysUntilFull: nil) == .ok, true)
    expect("d1 level big disk percent", DiskRules.level(freeGB: 150, totalGB: 2000, daysUntilFull: nil) == .low, true)
    expect("d1 level trend", DiskRules.level(freeGB: 100, totalGB: 500, daysUntilFull: 2) == .critical, true)
    expect("d1 level trend low", DiskRules.level(freeGB: 100, totalGB: 500, daysUntilFull: 10) == .low, true)
    expect("d1 level small", DiskRules.level(freeGB: 10, totalGB: 100, daysUntilFull: nil) == .critical, true)
    let t = Date(timeIntervalSince1970: 1_000_000)
    expect("d1 plan fresh", DiskRules.planStale(t, now: t.addingTimeInterval(100)), false)
    expect("d1 plan stale", DiskRules.planStale(t, now: t.addingTimeInterval(121)), true)
    func plan(_ kb: Int, _ ids: [String]) -> DiskFreeResult {
        DiskFreeResult(deleted: false, freeKB: nil, estimateKB: kb, freedKB: nil, failed: nil,
                       steps: ids.map { DiskFreeResult.Step(id: $0, kb: 1, what: nil, status: nil) }, trashedKB: nil)
    }
    expect("d1 plan change: same plan says nothing", DiskRules.planChange(old: plan(100, ["logs"]), new: plan(100, ["logs"])), String?.none as Any)
    expect("d1 plan change: a new estimate is told", DiskRules.planChange(old: plan(100, ["logs"]), new: plan(200, ["logs"])) != nil, true)
    expect("d1 plan change: a step that came or went is told", DiskRules.planChange(old: plan(100, ["logs"]), new: plan(100, ["worktrees-idle"])) != nil, true)
    expect("d1 plan change: no old plan, nothing to compare", DiskRules.planChange(old: nil, new: plan(100, [])), String?.none as Any)
    expect("d1 plan none", DiskRules.planStale(nil, now: t), true)
    expect("d1 docker error", DiskRules.checkError("docker-volumes", "Cannot connect to the Docker daemon").lowercased().contains("docker"), true)
    expect("d1 typed confirm", DiskRules.typedConfirmOK("vol1 ", expected: "vol1"), true)
    expect("d1 typed confirm wrong", DiskRules.typedConfirmOK("vol", expected: "vol1"), false)
    let items = (1...8).map { DiskRules.TrashItem(name: "f\($0)", kb: $0 * 10, modified: t.addingTimeInterval(-Double($0) * 86400)) }
    let v = DiskRules.trashView(items, now: t)
    expect("d1 trash biggest", v.biggest.map(\.name), ["f8", "f7", "f6", "f5", "f4"])
    expect("d1 trash recent", v.recent.map(\.name), ["f1", "f2", "f3", "f4", "f5", "f6"])
    let r = DiskFreeResult(deleted: true, freeKB: 1048576, estimateKB: nil, freedKB: 2048, failed: 1, steps: [.init(id: "npm", kb: 1024, what: "cache", status: "failed")], trashedKB: nil)
    let log = DiskRules.logText(r, at: t)
    expect("d1 log", log.contains("npm\tfailed") && log.contains("failed 1"), true)
}

@MainActor func suite_core_d1_dupes() {
    let t = Date(timeIntervalSince1970: 1_000_000)
    let m = ["/a/x": t, "/b/long/x": t.addingTimeInterval(100), "/c/x": t.addingTimeInterval(50)]
    let ps = ["/a/x", "/b/long/x", "/c/x"]
    expect("d1 dupes keep newest", DupeRules.toTrash(ps, rule: .newest, mtimes: m).sorted(), ["/a/x", "/c/x"])
    expect("d1 dupes keep oldest", DupeRules.toTrash(ps, rule: .oldest, mtimes: m).sorted(), ["/b/long/x", "/c/x"])
    expect("d1 dupes keep shortest", DupeRules.toTrash(ps, rule: .shortestPath, mtimes: m).sorted(), ["/b/long/x", "/c/x"])
    expect("d1 dupes single", DupeRules.toTrash(["/a"], rule: .newest, mtimes: [:]), [])
    let g = (try? JSONDecoder().decode(DiskDupes.self, from: Data(#"{"minMB":500,"groups":[{"hash":"h","kb":10,"paths":["/a/x","/b/y","/b/z"]}]}"#.utf8)))?.groups ?? []
    expect("d1 dupes exclude folder", DupeRules.apply(excluded: ["/b"], to: g).count, 0)
    expect("d1 dupes exclude one", DupeRules.apply(excluded: ["/a"], to: g).first?.paths ?? [], ["/b/y", "/b/z"])
    expect("d1 dupes clones", DupeRules.distinctCopies(["a", "b", "c"], cloneIDs: ["a": 1, "b": 1, "c": 2]), 2)
}

@MainActor func suite_core_d1_tasks() {
    func task(_ id: String, _ last: TaskFire?) -> ScheduledTask {
        ScheduledTask(id: id, name: nil, repo: "o/\(id)", blocks: [], schedule: TaskSchedule(kind: "daily", at: "02:00", date: nil, minute: nil, days: nil), model: nil, on: true, account: nil, last: last)
    }
    var h = TaskRules.record([:], tasks: [task("a", TaskFire(status: "pending", slot: "s1", session: nil, error: nil))])
    h = TaskRules.record(h, tasks: [task("a", TaskFire(status: "fired", slot: "s1", session: nil, error: nil))])
    expect("d1 tasks same slot replaced", h["a"]?.map(\.status) ?? [], ["fired"])
    for i in 2...14 { h = TaskRules.record(h, tasks: [task("a", TaskFire(status: "fired", slot: "s\(i)", session: nil, error: nil))]) }
    expect("d1 tasks max 10", h["a"]?.count ?? 0, 10)
    expect("d1 tasks removed task forgotten", TaskRules.record(h, tasks: []).isEmpty, true)
    let d = TaskRules.duplicate(task("a", TaskFire(status: "fired", slot: nil, session: nil, error: nil)))
    expect("d1 tasks duplicate", d.id.isEmpty && d.on == false && d.last == nil, true)
    let list = [task("a", nil), task("c", nil)]
    expect("d1 tasks restore", TaskRules.restore(task("b", nil), at: 1, in: list).map(\.id), ["a", "b", "c"])
    expect("d1 tasks restore once", TaskRules.restore(task("a", nil), at: 0, in: list).count, 2)
}

@MainActor func suite_core_d1_cooling() {
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("cool-\(UUID().uuidString)/thermal.jsonl")
    for i in 0..<5 { CoolingLog.append(CoolingSample(t: 1_000_000 + i * 60, c: 50, fan: 2000, st: 0, lpc: 0.4, pad: false), file: f) }
    expect("d1 cooling lines", CoolingLog.load(text: (try? String(contentsOf: f, encoding: .utf8)) ?? "").count, 5)
    // The reader keeps what it read and takes only the new lines.
    let reader = CoolingReader()
    expect("cooling reader: first look", reader.read(f).count, 5)
    CoolingLog.append(CoolingSample(t: 1_000_300, c: 51, fan: 2000, st: 0, lpc: 0.4, pad: false), file: f)
    expect("cooling reader: only the new line is added", reader.read(f).count, 6)
    expect("cooling reader: nothing new", reader.read(f).count, 6)
    expect("cooling: time of a line", CoolingLog.lineTime(Substring(#"{"t":1000300,"st":0}"#)), 1_000_300)
    expect("cooling: no time in a foreign line", CoolingLog.lineTime(Substring("junk")) == nil, true)
    try? FileManager.default.removeItem(at: f.deletingLastPathComponent())
}
