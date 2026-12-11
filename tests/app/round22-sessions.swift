// App tests: round 22 (app), the Claude Code sessions window (docs/IDEEN-22-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift.

import AppKit

@MainActor func suite_round22_sessions() {
    // 1: muted sessions are left out of the notifications, and stay muted only while they live.
    let a = controlSession20("a"), b = controlSession20("b")
    expect("22-1 muted left out", SessionControlText.unmuted([a, b], muted: ["a"]).map(\.session), ["b"])
    expect("22-1 nothing muted", SessionControlText.unmuted([a, b], muted: []).count, 2)
    expect("22-1 ended sessions are forgotten", SessionControlText.pruneMuted(["a", "gone"], live: [a, b]).sorted(), ["a"])
}
