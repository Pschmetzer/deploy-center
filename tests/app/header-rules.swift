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
}
