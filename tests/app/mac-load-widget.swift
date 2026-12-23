// Tests of shared/MacTrend.swift and the values app/Today.swift hands to the "Mac load" widget.

import Foundation

func suite_mac_load_widget() {
    let now = Date(timeIntervalSince1970: 1_800_000_000), end = 1_800_000_000
    // Two readings in the newest three minutes, one nine minutes ago, one too old, one from the future.
    let steps = MacTrend.steps([(t: end - 3600, load: 9), (t: end - 9 * 60, load: 0.52), (t: end - 100, load: 0.4), (t: end - 10, load: 1.26), (t: end + 60, load: 8)], now: now)
    let at: (Int) -> Double = { i in (steps ?? []).indices.contains(i) ? (steps ?? [])[i] ?? -1 : -2 }
    expect("mac trend: ten steps", steps?.count ?? 0, 10)
    expect("mac trend: the highest of a step, one decimal", at(9), 1.3)
    expect("mac trend: nine minutes ago is three steps back", at(6), 0.5)
    expect("mac trend: a step without a reading is a gap, not 0", steps?.compactMap { $0 }.count ?? 0, 2)
    expect("mac trend: a reading without a load is a gap too", MacTrend.steps([(t: end, load: nil), (t: end - 300, load: 1)], now: now) == nil, true)
    expect("mac trend: one step is no history", MacTrend.steps([(t: end, load: 1), (t: end - 5, load: 2)], now: now) == nil, true)

    expect("mac trend: a gap ends a line", MacTrend.lines([nil, 1, 2, nil, 3, nil]), [[1, 2], [4]])
    expect("mac trend: nothing, no line", MacTrend.lines([nil, nil]).isEmpty, true)
    expect("mac trend: a quiet Mac is measured against load 1", MacTrend.top([0.2, nil]), 1.0)
    expect("mac trend: a busy one against its own top", MacTrend.top([0.2, 2.5]), 2.5)

    let shapes = ["green", "yellow", "red", nil].map { MacTrend.symbol($0) }
    expect("mac trend: every level has a shape of its own", Set(shapes).count, 4)
    expect("mac trend: an unknown word is the ring", MacTrend.symbol("unknown"), "circle")

    // The live values wait five minutes, a new level does not.
    expect("mac live: nothing taken yet", TodaySummary.holdsLive(taken: nil, level: nil, current: nil, now: now), false)
    expect("mac live: held for five minutes", TodaySummary.holdsLive(taken: now.addingTimeInterval(-299), level: "green", current: "green", now: now), true)
    expect("mac live: then renewed", TodaySummary.holdsLive(taken: now.addingTimeInterval(-300), level: "green", current: "green", now: now), false)
    expect("mac live: a new level at once", TodaySummary.holdsLive(taken: now, level: "green", current: "red", now: now), false)
    expect("mac live: a clock set back renews", TodaySummary.holdsLive(taken: now.addingTimeInterval(600), level: "green", current: "green", now: now), false)
    let none = TodaySummary.macLive(perf: nil, celsius: nil, recent: [], now: now)
    expect("mac live: nothing known is nothing, never 0", none, TodaySummary.MacLive())
    expect("mac live: whole degrees", TodaySummary.macLive(perf: nil, celsius: 61.6, recent: [], now: now).celsius ?? -1, 62)

    var mac = DeploySnapshot.Today.Mac(level: "green", freeGB: nil)
    mac.perCore = 0.6; mac.celsius = 58; mac.trend = [0.4, nil, 0.6]
    let back = (try? DeploySnapshot.encoder.encode(mac)).flatMap { try? DeploySnapshot.decoder.decode(DeploySnapshot.Today.Mac.self, from: $0) }
    expect("mac live: the gap survives the snapshot", back == mac, true)
    let old = try? DeploySnapshot.decoder.decode(DeploySnapshot.Today.Mac.self, from: Data(#"{"level":"red"}"#.utf8))
    expect("mac live: an older snapshot has none", old?.trend == nil && old?.perCore == nil && old?.level == "red", true)
}
