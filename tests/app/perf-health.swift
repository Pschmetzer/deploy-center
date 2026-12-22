// App tests: what the pill and the menu bar say (PerfHealth.swift). Called from tests/app/main.swift.
import Foundation

/// A made-up status as the script writes it.
func perfStatus(_ level: String = "yellow", time: Int, extra: String = "") -> PerfStatus {
    try! JSONDecoder().decode(PerfStatus.self, from: Data(#"{"time":\#(time),"level":"\#(level)","load":{"one":8,"cores":8,"perCore":1.0}\#(extra)}"#.utf8))
}

@MainActor func suite_perf_health() {
    let t0 = 1_800_000_000, now = Date(timeIntervalSince1970: Double(t0))
    // --- level, outdated, unknown and missing are four things ---
    expect("perf health: fresh", PerfHealth.of(perfStatus("red", time: t0 - 60), now: now) == .level(.red), true)
    expect("perf health: outdated keeps its age", PerfHealth.of(perfStatus("red", time: t0 - 600), now: now) == .outdated(minutes: 10), true)
    expect("perf health: unknown level", PerfHealth.of(perfStatus("unknown", time: t0), now: now) == .unknown, true)
    expect("perf health: nothing yet", PerfHealth.of(nil, now: now) == .missing, true)
    expect("perf health: every state without a level says why",
           [PerfHealth.outdated(minutes: 5), .unknown, .missing].map { $0.reason != nil && $0.known == nil }, [true, true, true])
    expect("perf health: four texts", Set([PerfHealth.level(.green), .outdated(minutes: 5), .unknown, .missing].map(\.text)).count, 4)

    // --- trend ---
    func trend(_ old: Double, _ new: Double) -> PerfTrend? {
        PerfTrend.of((0..<25).map { perfPoint(t0 - 1440 + $0 * 60, load: $0 < 20 ? old : new) }, now: now, least: 0.15) { $0.lpc }
    }
    expect("perf trend: up, down, flat", [trend(0.5, 1), trend(1, 0.5), trend(0.5, 0.55)] == [.up, .down, .flat], true)
    expect("perf trend: a small change at a high load is flat", trend(4, 4.4) == .flat, true)
    expect("perf trend: too few readings say nothing", PerfTrend.of([perfPoint(t0)], now: now, least: 0.15) { $0.lpc } == nil, true)

    // --- cause ---
    let busy = #","checks":{"running":2,"cap":2,"runs":[{"pid":1,"name":"eslint","weight":1},{"pid":2,"name":"vitest","weight":3}]},"top":[{"pid":3,"mb":4000,"group":"chrome","name":"chrome"}]"#
    let s = perfStatus(time: t0, extra: busy)
    expect("perf cause: the heaviest check", PerfPillText.cause(s, .yellow, demo: false) ?? "", "vitest")
    expect("perf cause: under memory pressure the biggest process", PerfPillText.cause(perfStatus(time: t0, extra: busy + #","memoryTight":true"#), .red, demo: false) ?? "", "chrome")
    expect("perf cause: a quiet Mac has none", PerfPillText.cause(s, .green, demo: false) == nil, true)
    expect("perf cause: an old status without names", PerfPillText.cause(perfStatus(time: t0), .yellow, demo: false) == nil, true)
    expect("perf title", PerfPillText.title(.level(.yellow), s, demo: false), PerfLevel.yellow.text + ", vitest")
    expect("perf title: outdated names no cause", PerfPillText.title(.outdated(minutes: 5), s, demo: false), PerfHealth.outdated(minutes: 5).text)

    // --- figures ---
    expect("perf pressure: missing is nothing", PerfPillText.pressure(s) == nil, true)
    expect("perf pressure: at warn", PerfPillText.pressure(perfStatus(time: t0, extra: #","pressure":{"level":2}"#)) != nil, true)
    expect("perf age", [30, 240, 7200].map { PerfPillText.age(t0 - $0, now: now) }, [L("just now", "gerade eben"), L("4 min ago", "vor 4 min"), L("2 h ago", "vor 2 h")])
    expect("perf menu number: a dash when outdated", [PerfPillText.menuNumber(.level(.yellow), s), PerfPillText.menuNumber(.outdated(minutes: 5), s)], [decimal(1.0), "–"])

    // --- demo names ---
    expect("perf names: tools stay, others get a stand-in", [PerfNames.show("vitest", demo: true), PerfNames.show("acme-api", demo: true)], ["vitest", Demo.standIn("acme-api")])
    expect("perf names: untouched outside the demo", PerfNames.show("acme-api", demo: false), "acme-api")

    // --- the chart in words ---
    let runs = PerfStats.runs([perfPoint(t0, load: 1), perfPoint(t0 + 60, load: 3), perfPoint(t0 + 120, load: 1), perfPoint(t0 + 6000, load: 2)]) { $0.lpc }
    let words = PerfChartDescriptor.summary(runs, limit: 1, day: false)
    expect("perf chart words: highest, limit and one gap", words.contains(decimal(3)) && words.contains(decimal(1)) && words.contains(L("1 gap", "1 Lücke")), true)
    expect("perf chart words: nothing measured", PerfChartDescriptor.summary([], limit: nil, day: false), L("No figures.", "Keine Werte."))
}
