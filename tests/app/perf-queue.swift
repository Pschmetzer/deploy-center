// App tests: waiting checks, the agent's age, before/after and the "never suggest" notes (PerfQueue.swift, Relief.swift,
// ReliefNever.swift). Called from tests/app/main.swift.
import Foundation

@MainActor func suite_perf_queue() {
    let t0 = 1_800_000_000
    // --- the line ---
    let started: [Int32: Int] = [11: t0 - 100, 12: t0 - 50, 13: t0 + 500]
    let line = PerfQueue.line(["\(t0 + 30).12", "\(t0).11", "\(t0 + 40).13", "\(t0).99", "junk", "x.y"]) { started[$0] }
    expect("perf queue: oldest first; gone, reused and foreign ones left out", line.map { "\($0.place):\($0.pid)" }, ["1:11", "2:12"])
    expect("perf queue: the command up to its first option", PerfQueue.command("bash deploys perf gate --quiet -- npm run verify --token=abc") ?? "", "npm run verify")
    expect("perf queue: no path, no assignment", PerfQueue.command("bash deploys perf gate -- KEY=abc npm test") == nil && PerfQueue.command("bash deploys perf gate -- npx /a/b") == "npx", true)
    expect("perf queue: a bare wait has no command", PerfQueue.commands("  11 bash deploys perf wait --quiet\n 12 bash x -- npm test\n"), [12: "npm test"])

    // --- the estimate: closed for 4, 10 and 20 minutes before, now for 5 ---
    func gate(_ blocks: [(closed: Bool, minutes: Int)]) -> [PerfHistoryPoint] {
        var out: [PerfHistoryPoint] = []
        for b in blocks { for _ in 0..<b.minutes { var p = perfPoint(t0 + out.count * 60); p.adm = b.closed ? 0 : 1; out.append(p) } }
        return out
    }
    let pts = gate([(false, 5), (true, 4), (false, 5), (true, 10), (false, 5), (true, 20), (false, 5), (true, 5)])
    expect("perf queue: the median of the longer times left", PerfQueue.estimate(place: 1, pts, open: false) ?? -1, 900)
    expect("perf queue: every place adds the distance", PerfQueue.estimate(place: 3, pts, open: false) ?? -1, 940)
    expect("perf queue: open is only the line", PerfQueue.estimate(place: 2, pts, open: true) ?? -1, 20)
    expect("perf queue: closed longer than ever, no guess", PerfQueue.estimate(place: 1, gate([(true, 3), (false, 5), (true, 30)]), open: false) == nil, true)
    expect("perf queue: the history says open, no guess", PerfQueue.estimate(place: 1, gate([(true, 3), (false, 1)]), open: false) == nil, true)

    // --- the agent's age ---
    var new = perfPoint(t0); new.adm = 1
    let now = Date(timeIntervalSince1970: Double(t0 + 60))
    expect("perf agent: lines without adm are from an older one", PerfAgent.older([perfPoint(t0)], now: now), true)
    expect("perf agent: current", PerfAgent.older([perfPoint(t0 - 60), new], now: now), false)
    expect("perf agent: not running is not old", PerfAgent.older([perfPoint(t0 - 3600)], now: now) || PerfAgent.older([], now: now), false)

    // --- before and after ---
    func rec(_ at: Double) -> ReliefRecord { ReliefRecord(at: at, action: .quitApp, kind: .app, name: "Example Chat", mb: 900, loadBefore: 6.2, freeBefore: 8) }
    var h = ReliefHistory(file: nil)
    for at in [100.0, 1000, 1010, 1035] { h.add(rec(at)) }
    h.measured(load: 4, free: 20, at: 1040)
    expect("relief after: only what was done 20 to 120 s ago", h.records.map { $0.loadSoon != nil }, [false, true, true, false])
    h.measured(load: 1, free: 90, at: 1060)
    expect("relief after: a reading is kept", h.records.map { $0.loadSoon ?? 0 }, [0.0, 4.0, 4.0, 1.0])
    expect("relief after: the text", h.records[1].soon.map { $0.contains(decimal(6.2)) && $0.contains(decimal(4)) && $0.contains("40 s") && $0.contains("20 %") } ?? false, true)
    expect("relief after: shown until the minute is there", h.records[1].effect([], now: Date(timeIntervalSince1970: 1100)) == h.records[1].soon, true)
    let old = try? JSONDecoder().decode(ReliefRecord.self, from: Data(#"{"at":1,"action":"pause","kind":"app","name":"a","mb":1,"loadBefore":1}"#.utf8))
    expect("relief after: older records still read", old != nil && old?.soon == nil, true)

    // --- never suggest ---
    let day0 = Date(timeIntervalSince1970: Double(t0)), day = { (n: Double) in day0.addingTimeInterval(n * 86_400) }
    var n = ReliefNever()
    n.sync(["com.example.a", "com.example.b"], now: day0)
    n.reason("com.example.a", "  holds my calls \n")
    n.sync(["com.example.a"], now: day(10))
    expect("relief never: follows the list, keeps date and reason", [n.entries.count == 1, n.entries["com.example.a"]?.since == Double(t0), n.entries["com.example.a"]?.reason == "holds my calls"], [true, true, true])
    expect("relief never: due after 30 days", [n.due("com.example.a", now: day(29)), n.due("com.example.a", now: day(30)), n.due("com.example.b", now: day(99))], [false, true, false])
    n.keep("com.example.a", now: day(30))
    expect("relief never: keep gives 30 more", [n.due("com.example.a", now: day(59)), n.due("com.example.a", now: day(60))], [false, true])
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("relief-never-\(UUID().uuidString)"), f = dir.appendingPathComponent("relief-never.json")
    n.write(f)
    expect("relief never: survives a restart", ReliefNever.read(f) == n, true)
    try? FileManager.default.removeItem(at: dir)
}
