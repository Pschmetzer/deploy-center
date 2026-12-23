// The "Mac load" widget's figures: the three hours from history.jsonl, unknown values, and when a change counts.
import Foundation

@MainActor func suite_mac_load_widget() {
    typealias Mac = DeploySnapshot.Today.Mac
    let step = MacLoadHistory.seconds, n = MacLoadHistory.count
    let end = 3_000_000 * step                                // a full step
    let now = Date(timeIntervalSince1970: Double(end + 120))
    expect("mac widget: the last finished step", MacLoadHistory.end(now), end)
    expect("mac widget: the newest line may be late", MacLoadHistory.end(Date(timeIntervalSince1970: Double(end + 60))), end - step)

    func p(_ t: Int, _ level: String?, _ load: Double?, peak: Double? = nil) -> PerfHistoryPoint {
        var q = PerfHistoryPoint(t: t, lvl: level, lpc: load, swap: nil, free: nil, checks: nil, disk: nil)
        if let peak { q.pk = PerfHistoryPeak(l: peak, s: nil, o: nil) }
        return q
    }
    let points = [p(end - 60, "green", 0.52), p(end - 120, "red", 0.9, peak: 4.21), p(end - 180, "yellow", 1.3),
                  p(end - 2 * step - 60, "green", nil), p(end + 30, "red", 9), p(end - n * step - 60, "red", 9)]
    let s = MacLoadHistory.steps(points, now: now)
    expect("mac widget: eighteen steps", s.count, n)
    expect("mac widget: worst level and highest load of a step", s.last == Mac.Step(level: "red", load: 4.2), true)
    expect("mac widget: nothing measured is a gap, not 0", s[n - 2] == Mac.Step(), true)
    expect("mac widget: a level without a load", s[n - 3] == Mac.Step(level: "green"), true)
    expect("mac widget: lines outside the three hours are left out", s[0] == Mac.Step(), true)
    expect("mac widget: no history, no steps", MacLoadHistory.steps([], now: now).isEmpty, true)

    // Unknown stays unknown.
    let none = TodaySummary.macExtra(perf: nil, thermal: .nominal, brakeFile: nil, now: now)
    expect("mac widget: no reading, no load and no temperature", none.loadPerCore == nil && none.celsius == nil && none.history.isEmpty, true)
    let perf = try! JSONDecoder().decode(PerfStatus.self, from: Data(#"{"time":1,"level":"yellow","load":{"one":10,"cores":8,"perCore":1.25}}"#.utf8))
    let extra = TodaySummary.macExtra(perf: perf, thermal: .nominal, brakeFile: nil, now: now, celsius: 71.6, history: s)
    expect("mac widget: whole degrees", extra.celsius ?? -1, 72)
    expect("mac widget: load with one decimal", abs((extra.loadPerCore ?? 0) - 1.3) < 0.001, true)
    let noLoad = try! JSONDecoder().decode(PerfStatus.self, from: Data(#"{"time":1,"level":"yellow"}"#.utf8))
    expect("mac widget: a reading without a load is unknown", TodaySummary.macExtra(perf: noLoad, thermal: .nominal, brakeFile: nil, now: now).loadPerCore == nil, true)

    // Small moves keep the last value; big ones, a new level and a value that appears or goes do not.
    let last = Mac(level: "green", freeGB: 20, loadPerCore: 0.7, celsius: 58)
    func calm(_ change: (inout Mac) -> Void) -> Bool {
        var m = last; change(&m)
        return MacLoadHistory.calmed(m, last: last) == last
    }
    expect("mac widget: a small move is held", calm { $0.loadPerCore = 0.9; $0.celsius = 60 }, true)
    expect("mac widget: 0.3 per core counts", calm { $0.loadPerCore = 1.0 }, false)
    expect("mac widget: 3 degrees count", calm { $0.celsius = 61 }, false)
    expect("mac widget: another free memory brings all values", calm { $0 = Mac(level: "green", freeGB: 21, loadPerCore: 0.8, celsius: 58) }, false)
    expect("mac widget: a sensor that is gone is shown as gone", calm { $0.celsius = nil }, false)
    expect("mac widget: the first reading as it is", MacLoadHistory.calmed(last, last: nil) == last, true)
    expect("mac widget: no reading stays none", MacLoadHistory.calmed(nil, last: last) == nil, true)
}
