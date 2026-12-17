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
    expect("the newest reason, a link", stuck.first.map { $0.reason + " " + ($0.url ?? "") } ?? "", "new https://github.com/a/b/pull/1")

    expect("waiting link", DeepLink.panel(URL(string: "deploycenter://waiting")!) == .waiting, true)
    expect("speed link only looks", DeepLink.panel(URL(string: "deploycenter://speed?on=1")!) == .speed, true)
}

@MainActor func suite_neu176_dayline() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let day = 86_400.0, noon = 1_800_000_000.0 - 1_800_000_000.0.truncatingRemainder(dividingBy: day) + 43_200
    func m(_ at: Double) -> SpeedJournalEntry { SpeedJournalEntry(at: at, kind: "merge", text: "", repo: nil, pr: nil, url: nil, result: "merged") }
    let now = Date(timeIntervalSince1970: noon)
    expect("176 nothing", SpeedStats.dayLine([], now: now, calendar: cal) == nil, true)
    let l = SpeedStats.dayLine([m(noon), m(noon + 1), m(noon - day), m(noon - 2 * day), m(noon - 2 * day), m(noon - 2 * day)], now: now, calendar: cal) ?? ""
    expect("176 today", l.contains(L("Today 2 merged", "Heute 2 gemergt")), true)
    expect("176 record", l.contains(L("record 3", "Rekord 3")), true)
    expect("176 streak", l.contains(L("3-day streak", "3 Tage in Folge")), true)
    let morning = SpeedStats.dayLine([m(noon - day)], now: now, calendar: cal) ?? ""
    expect("176 no merge yet today", morning.contains(L("Today 0 merged", "Heute 0 gemergt")), true)
}
