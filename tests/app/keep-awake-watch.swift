// What ends keeping awake by itself (KeepAwakeWatch.swift).
import Foundation

func suite_keep_awake_watch() {
    let t = Date(timeIntervalSince1970: 1_000_000)
    let first = KeepAwake.quiet(since: nil, working: false, now: t)
    expect("sessions: the first quiet read starts the clock", first.since == t && !first.over, true)
    expect("sessions: over after five quiet minutes", KeepAwake.quiet(since: t, working: false, now: t + 300).over, true)
    expect("sessions: not yet before that", KeepAwake.quiet(since: t, working: false, now: t + 299).over, false)
    expect("sessions: one that works starts over", KeepAwake.quiet(since: t, working: true, now: t + 900).since == nil, true)
    expect("sessions: an unreadable list keeps the Mac awake", KeepAwake.quiet(since: t, working: nil, now: t + 900).over, false)
}
