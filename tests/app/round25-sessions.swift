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

@MainActor func suite_round25_pace() {
    // 2: steps per hour, from 30 minutes and 10 steps on.
    let s = controlSession20("a", extra: #","startedAt":1000,"tools":30"#)
    expect("25-2 pace", SessionControlText.pace(s, now: Date(timeIntervalSince1970: 1000 + 7200)) ?? "nil", L("15 steps/h", "15 Schritte/h"))
    expect("25-2 too early", SessionControlText.pace(s, now: Date(timeIntervalSince1970: 1000 + 600)) ?? "nil", "nil")
    let few = controlSession20("b", extra: #","startedAt":1000,"tools":4"#)
    expect("25-2 too few steps", SessionControlText.pace(few, now: Date(timeIntervalSince1970: 1000 + 7200)) ?? "nil", "nil")
}

@MainActor func suite_round25_new() {
    // 3: new for five minutes after the start.
    let s = controlSession20("a", extra: #","startedAt":1000"#)
    expect("25-3 new", SessionControlText.isNew(s, now: Date(timeIntervalSince1970: 1000 + 120)), true)
    expect("25-3 not any more", SessionControlText.isNew(s, now: Date(timeIntervalSince1970: 1000 + 300)), false)
    expect("25-3 no start", SessionControlText.isNew(controlSession20("b"), now: Date()), false)
}
