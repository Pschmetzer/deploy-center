// App tests: speed journal figures and the look-only links. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_r33_speed_history() {
    let now = 100_000.0
    func e(_ at: Double, _ kind: String, _ result: String?, pr: Int? = nil, text: String = "") -> SpeedJournalEntry {
        SpeedJournalEntry(at: at, kind: kind, text: text, repo: pr == nil ? nil : "a/b", pr: pr, url: nil, result: result)
    }
    let bins = SpeedStats.hourly([e(now - 10, "merge", "merged"), e(now - 3700, "merge", "merged"), e(now - 90_000, "merge", "merged"), e(now - 5, "resolve", "failed")], now: now)
    expect("24 bins, the running hour last", [bins.count, bins[23], bins[22], bins.reduce(0, +)], [24, 1, 1, 2])

    expect("no estimate without merges", SpeedStats.eta(backlog: 5, mergedLastHour: 0) == nil, true)
    expect("no estimate without backlog", SpeedStats.eta(backlog: 0, mergedLastHour: 5) == nil, true)
    expect("estimate in hours", SpeedStats.eta(backlog: 30, mergedLastHour: 10)?.contains("3 h") == true, true)

    let log = [e(9, "resolve", "failed", pr: 1, text: "new"), e(8, "resolve", "failed", pr: 1, text: "old"),
               e(7, "merge", "merged", pr: 2), e(6, "resolve", "failed", pr: 2), e(5, "resolve", "failed", pr: 2),
               e(4, "resolve", "failed", pr: 3)]
    let stuck = SpeedStats.stuck(log)
    expect("only the repeated, unmerged one hangs", stuck.map(\.pr), [1])
    expect("the newest reason, a link", stuck.first.map { $0.reason + " " + ($0.url ?? "") }, "new https://github.com/a/b/pull/1")

    let sum = SpeedStats.sum([e(20, "merge", "merged"), e(21, "deploy", nil, text: "3 started, 1 skipped"), e(22, "deploy", nil, text: "started nothing"), e(1, "merge", "merged")], since: 10)
    expect("merged and started since", [sum.merged, sum.deploys], [1, 3])

    expect("stopped run is over", SpeedStats.ended(wasActive: true, oldBacklog: 4, active: false, backlog: 4), true)
    expect("emptied backlog is over", SpeedStats.ended(wasActive: true, oldBacklog: 1, active: true, backlog: 0), true)
    expect("still empty is not again", SpeedStats.ended(wasActive: true, oldBacklog: 0, active: true, backlog: 0), false)
    expect("off stays quiet", SpeedStats.ended(wasActive: false, oldBacklog: 0, active: false, backlog: 0), false)

    expect("waiting link", DeepLink.panel(URL(string: "deploycenter://waiting")!), .waiting)
    expect("speed link only looks", DeepLink.panel(URL(string: "deploycenter://speed?on=1")!), .speed)
}
