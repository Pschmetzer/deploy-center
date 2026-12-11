// App tests: round 27 (app), the Claude Code sessions window (docs/IDEEN-27-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift, `controlSession(...)` from round18-sessions.swift.

import AppKit

@MainActor func suite_round27_wait() {
    // 1: waiting 15 min or more; once per wait; silent on the first look; not muted.
    let long = controlSession("long", state: "waiting", idleS: 1000)
    let short = controlSession("short", state: "waiting", idleS: 300)
    let first = SessionControlText.newlyLongWaiting([long, short], seen: nil, muted: [])
    expect("27-1 first look silent", first.announce.count, 0)
    expect("27-1 remembered", first.keep.count, 1)
    expect("27-1 new wait announced", SessionControlText.newlyLongWaiting([long, short], seen: [], muted: []).announce.map(\.session), ["long"])
    expect("27-1 once per wait", SessionControlText.newlyLongWaiting([long], seen: first.keep, muted: []).announce.count, 0)
    expect("27-1 muted", SessionControlText.newlyLongWaiting([long], seen: [], muted: ["long"]).announce.count, 0)
}
