// App tests: round 28 (app), the Claude Code sessions window (docs/IDEEN-28-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift, `controlSession(...)` from round18-sessions.swift.

import AppKit

@MainActor func suite_round28_steps() {
    // 1: steps since the message; nothing before a step or without counts.
    expect("28-1 steps", SessionControlText.stepsSince(atSend: 30, now: 42) ?? "nil", L("since then 12 steps", "seitdem 12 Schritte"))
    expect("28-1 one", SessionControlText.stepsSince(atSend: 30, now: 31) ?? "nil", L("since then 1 step", "seitdem 1 Schritt"))
    expect("28-1 none yet", SessionControlText.stepsSince(atSend: 30, now: 30) ?? "nil", "nil")
    expect("28-1 no counts", SessionControlText.stepsSince(atSend: nil, now: 30) ?? "nil", "nil")
}

@MainActor func suite_round28_pickedup() {
    // 2: picked up once nothing waits unread.
    expect("28-2 picked up", SessionControlText.pickedUp(pending: false) ?? "nil", L("picked up", "abgeholt"))
    expect("28-2 still waiting", SessionControlText.pickedUp(pending: true) ?? "nil", "nil")
}
