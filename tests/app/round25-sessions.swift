// App tests: round 25 (app), the Claude Code sessions window (docs/IDEEN-25-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift, `controlSession(...)` from round18-sessions.swift.

import AppKit

@MainActor func suite_round25_search() {
    // 1: the own name is searched too.
    let a = controlSession20("a")
    expect("25-1 by name", SessionControlText.matches(a, "login", label: "Login rework"), true)
    expect("25-1 name and folder", SessionControlText.matches(a, "shop rework", label: "Login rework"), true)
    expect("25-1 no name", SessionControlText.matches(a, "login"), false)
}
