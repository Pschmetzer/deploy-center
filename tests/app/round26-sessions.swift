// App tests: round 26 (app), the Claude Code sessions window (docs/IDEEN-26-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift, `controlSession(...)` from round18-sessions.swift.

import AppKit

@MainActor func suite_round26_event() {
    // 1: the last event in words; an unknown one by its name; none for none.
    expect("26-1 stop", SessionControlText.eventText("Stop") ?? "nil", L("Last: finished its step", "Zuletzt: hat ihren Schritt beendet"))
    expect("26-1 compact", SessionControlText.eventText("PreCompact") ?? "nil", L("Last: is compacting its context", "Zuletzt: verdichtet ihren Kontext"))
    expect("26-1 unknown", SessionControlText.eventText("NewHook") ?? "nil", L("Last: NewHook", "Zuletzt: NewHook"))
    expect("26-1 none", SessionControlText.eventText(nil) ?? "nil", "nil")
}
