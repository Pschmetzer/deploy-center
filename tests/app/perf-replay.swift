// App tests: the replay of a history file (PerfReplay.swift). Called from tests/app/main.swift.
import Foundation

@MainActor func suite_perf_replay() {
    let t0 = 1_800_000_000
    let old = #"{"t":\#(t0),"lvl":"green","lpc":0.4,"swap":100,"free":50,"checks":0,"disk":200}"#
    let new = #"{"t":\#(t0 + 60),"lvl":"red","lpc":5,"swap":2048,"free":8,"checks":3,"disk":90,"pr":4,"so":12,"l1":40,"w":3,"adm":0,"ses":2,"g":[["claude",4000]],"top":[["acme-api",900,"dev"],["vitest",800,"checks"]]}"#
    func file(_ lines: [String]) -> PerfReplayFile? { PerfReplayFile(Data(lines.joined(separator: "\n").utf8)) }

    let f = file([new, "broken", old, #"{"t":5}"#])!
    expect("perf replay: in order, foreign lines left out", f.points.map(\.t), [t0, t0 + 60])
    expect("perf replay: names are replaced also outside demo mode", f.points[1].top?.map(\.name) ?? [], [Demo.standIn("acme-api"), "vitest"])
    expect("perf replay: not a history", file(["{}", "x"]) == nil && file([old]) == nil && file([#"{"t":1}"#, #"{"t":2}"#]) == nil, true)

    let r = f.frame(1, limits: nil, cap: 2)
    expect("perf replay: the line as a status", [r.status.time, r.status.load.cores, r.status.swap.usedMB, r.status.checks.running, r.status.checks.cap, r.status.claudeSessions], [t0 + 60, 8, 2048, 3, 2, 2])
    expect("perf replay: closed gate, tight memory", [r.status.admit, r.status.memoryTight ?? false], [false, true])
    expect("perf replay: its time counts as now", PerfHealth.of(r.status, now: r.now) == .level(.red), true)
    expect("perf replay: a group without a count", PerfText.top(r.status), [PerfStats.groupLabel("claude") + " – " + PerfText.gb(4000)])
    let first = f.frame(-3, limits: nil, cap: 2)
    expect("perf replay: nothing from later, an old line has no pressure", first.points.count == 1 && first.status.pressure == nil && first.status.admit, true)
    expect("perf replay: past the end is the end", f.frame(99, limits: nil, cap: 0).points.count, 2)

    func gauge(_ used: Int, _ free: Int?, _ level: String, _ rate: Double? = nil) -> PerfTone {
        let s = r.status
        return PerfTone.swap(PerfStatus(time: s.time, level: level, reasons: [], admit: true, load: s.load,
                       swap: .init(usedMB: used, freeMB: free, swapoutMBPerMin: rate), checks: s.checks, claudeSessions: 0, groups: []))
    }
    expect("swap gauge: no swap file, or an old line, is not full", [gauge(0, nil, "green"), gauge(0, 0, "red"), gauge(100, nil, "red")], [PerfTone.green, .green, .green])
    expect("swap gauge: little free is full only when the level says so",
           [gauge(500, 100, "green"), gauge(500, 100, "yellow", 4), gauge(500, 100, "red"), gauge(4000, 2000, "yellow")], [PerfTone.green, .yellow, .red, .yellow])
}
