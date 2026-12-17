// The top bar shows less when all is well (HeaderRules.swift).
import Foundation

func suite_header_rules() {
    expect("header: disk pill hidden with room", HeaderRules.diskPillVisible(freeGB: 200, ok: true, busy: false), false)
    expect("header: disk pill shown under 50 GB", HeaderRules.diskPillVisible(freeGB: 45, ok: true, busy: false), true)
    expect("header: disk pill shown when low", HeaderRules.diskPillVisible(freeGB: 80, ok: false, busy: false), true)
    expect("header: disk pill shown while freeing", HeaderRules.diskPillVisible(freeGB: 200, ok: true, busy: true), true)
    expect("header: disk pill shown when unknown", HeaderRules.diskPillVisible(freeGB: nil, ok: true, busy: false), true)
    expect("header: awake only when on", "\(HeaderRules.awakePillVisible(on: true)) \(HeaderRules.awakePillVisible(on: false))", "true false")
    expect("header: stamp fresh", HeaderRules.stampAge(minutes: 3, refreshMinutes: 1) == .fresh, true)
    expect("header: stamp yellow after 5 min", HeaderRules.stampAge(minutes: 6, refreshMinutes: 5) == .aging, true)
    expect("header: stamp red after twice the interval", HeaderRules.stampAge(minutes: 11, refreshMinutes: 5) == .old, true)
    expect("header: failure alarm", "\(HeaderRules.failureAlarm(all: 273, failed: 210)) \(HeaderRules.failureAlarm(all: 3, failed: 3)) \(HeaderRules.failureAlarm(all: 20, failed: 2))", "true false false")
    expect("header: load text", HeaderRules.loadText(load: 3.25, freePct: nil).hasPrefix("· " + L("load ", "Last ")), true)
    expect("header: load text with RAM", HeaderRules.loadText(load: 1, freePct: 41.2).contains("41"), true)
    let ms = [Store.Message(date: Date(), text: "a failed\nmore", ok: false), Store.Message(date: Date(), text: "fine", ok: true)]
    expect("header: failure list", HeaderRules.failureList(ms, since: .distantPast).contains("• a failed"), true)
    expect("header: failure list empty", HeaderRules.failureList(ms, since: Date().addingTimeInterval(60)), "")
    expect("header: thousands mark", uiInt(1234), isGerman ? "1.234" : "1,234")
    let sp = try? JSONDecoder().decode(SpeedStatus.self, from: Data(#"{"backlog":5,"mergedLastHour":2,"lastRound":{"failed":3}}"#.utf8))
    expect("speed: stuck count in the badge", sp.map { SpeedText.badge($0).contains(L("3 stuck", "3 hängen")) } ?? false, true)
    let sq = try? JSONDecoder().decode(SpeedStatus.self, from: Data(#"{"backlog":5,"mergedLastHour":2}"#.utf8))
    expect("speed: no stuck count without failures", sq.map { !SpeedText.badge($0).contains(L("stuck", "hängen")) } ?? false, true)
}
