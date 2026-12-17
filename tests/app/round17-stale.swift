// App tests: round 17 (app), idea 12: the last list, grey, after a failed load. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round17_stale() {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    expect("17-12 grey: failed with an earlier list", StaleList.greyed(.vercel, failed: [.vercel], loadedAt: [.vercel: t0]), true)
    expect("17-12 not grey: the other platform failed", StaleList.greyed(.render, failed: [.vercel], loadedAt: [.render: t0]), false)
    expect("17-12 not grey: nothing loaded yet", StaleList.greyed(.vercel, failed: [.vercel], loadedAt: [:]), false)
    expect("17-12 age: under a minute", StaleList.age(t0, now: t0.addingTimeInterval(30)), L("less than a minute ago", "vor weniger als einer Minute"))
    expect("17-12 age: minutes", StaleList.age(t0, now: t0.addingTimeInterval(12 * 60 + 5)), L("12 min ago", "vor 12 Min"))
    expect("17-12 age: hours", StaleList.age(t0, now: t0.addingTimeInterval(3 * 3600)), L("3 h ago", "vor 3 Std"))
    expect("17-12 age: days", StaleList.age(t0, now: t0.addingTimeInterval(3 * 86400)), L("3 days ago", "vor 3 Tagen"))
    expect("17-12 age: a clock that is off", StaleList.age(t0, now: t0.addingTimeInterval(-600)), L("less than a minute ago", "vor weniger als einer Minute"))
    expect("17-12 as of names the time", StaleList.asOf(t0, now: t0.addingTimeInterval(720)).hasSuffix("(" + uiTime(t0) + ")"), true)
}
