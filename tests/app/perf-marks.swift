// App tests: the marks on the performance charts and "what ran then" (PerfMarks.swift). Called from tests/app/main.swift.
import Foundation

@MainActor func suite_perf_marks() {
    let log = """
    2026-12-01 09:00:00 reap: stopped 4711 check (hang: no CPU for 15 min) after 50 min, 900 MB, 7 processes, in /tmp/example-shop: node vitest
    2026-12-01 09:01:00 clean (dry run): would stop 12 (rule A, 40 min) tsc
    2026-12-01 09:02:00 clean: TERM 12 (rule A, 40 min) tsc
    2026-12-01 09:03:00 shed: stopped 13 dev server (idle, level red), 700 MB, 3 processes, in /tmp/example-shop: next dev
    2026-12-01 09:04:00 pause: STOP run 14 (5 processes, vitest), load 5.1 per core
    2026-12-01 09:05:00 pause: CONT run 14 (5 processes, calm)
    2026-12-01 09:06:00 quit: asking Example Chat to quit (red, idle 40 min, about 900 MB)
    2026-12-01 09:06:05 quit: Example Chat quit, about 900 MB
    2026-12-01 09:07:00 docker: idle stop example-db (idle 121 min, level green)
    2026-12-01 09:08:00 docker: stopped example-api by hand
    2026-12-01 09:09:00 docker: woke example-api
    not a line
    """
    let marks = PerfLogMarks.parse(log, from: .distantPast, mask: { "<\($0)>" })
    expect("perf marks: kinds", marks.map(\.kind.rawValue), ["ended", "ended", "ended", "quit", "quit", "docker", "docker"])
    expect("perf marks: names masked, no folder", marks.map(\.detail).suffix(3), ["<Example Chat> " + L("quit", "beendet"), "<example-db>", "<example-api>"])
    expect("perf marks: no path in any detail", marks.contains { $0.detail.contains("/") }, false)
    expect("perf marks: a paused check by name", marks[3].detail, "vitest " + L("paused", "pausiert"))
    expect("perf marks: only since", PerfLogMarks.parse(log, from: marks[4].date).count, 3)

    // The same click is in the log and in the app's own history: one mark.
    func rec(_ a: ReliefAction, _ name: String, _ at: Date) -> ReliefRecord {
        ReliefRecord(at: at.timeIntervalSince1970, action: a, kind: .app, name: name, mb: 1, loadBefore: 1, freeBefore: nil)
    }
    let own = [rec(.stopRun, "vitest", marks[0].date.addingTimeInterval(5)), rec(.quitApp, "Example Chat", marks[4].date), rec(.quitApp, "Example Mail", marks[4].date)]
    expect("perf marks: what the log has is left out", PerfLogMarks.relief(own, from: .distantPast, log: marks, mask: { "<\($0)>" }).map(\.detail), ["<Example Mail> " + ReliefAction.quitApp.verb])

    // --- the gate and the brake ---
    let t0 = 1_800_000_000
    var pts = (0..<10).map { perfPoint(t0 + $0 * 60, "red", load: Double($0 == 6 ? 9 : 1)) }
    for i in pts.indices { pts[i].adm = (2...5).contains(i) || i == 8 ? 0 : 1 }
    expect("perf marks: only a gate closed for 3 minutes", PerfLogMarks.gate(pts).map(\.detail), ["4 min"])
    let from = Date(timeIntervalSince1970: Double(t0)), to = from.addingTimeInterval(3600)
    expect("perf brake: cut to the range", PerfLogMarks.brake("\(t0 + 9000)\n", written: from.addingTimeInterval(-60), from: from, to: to) == from...to, true)
    expect("perf brake: over before the range", PerfLogMarks.brake("\(t0 - 60)", written: from.addingTimeInterval(-600), from: from, to: to) == nil, true)
    expect("perf brake: no file", PerfLogMarks.brake(nil, written: nil, from: from, to: to) == nil, true)

    // --- what ran then ---
    expect("perf moment: the spike next to the click", PerfMoment.spike(near: from.addingTimeInterval(300), pts, within: 120) { $0.lpc }?.t ?? 0, t0 + 360)
    expect("perf moment: nothing over a hole", PerfMoment.spike(near: from.addingTimeInterval(3000), pts, within: 120) { $0.lpc } == nil, true)
    var p = perfPoint(t0, "red", load: 5, swap: 2048)
    p.pr = 4; p.top = [PerfHistoryProc(name: "vitest", mb: 3072, group: "checks")]
    let rows = PerfMoment.rows(p)
    expect("perf moment: only what was measured", rows.count, 5)
    expect("perf moment: the process with its memory", rows.last?.value ?? "", "vitest " + PerfText.gb(3072))
    expect("perf moment: around it", PerfMoment.around(p, [PerfMark(kind: .deploy, date: from.addingTimeInterval(200)), PerfMark(kind: .deploy, date: from.addingTimeInterval(400))], seconds: 300).count, 1)
}
