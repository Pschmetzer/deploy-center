// App tests: round 24 (app), the Claude Code sessions window (docs/IDEEN-24-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift, `controlSession(...)` from round18-sessions.swift.

import AppKit

@MainActor func suite_round24_length() {
    // 1: counted as sent (trimmed), noted from 1500, Send off over 2000 and for an empty text.
    expect("24-1 short: no note", SessionControlText.lengthNote("Run the tests.") ?? "nil", "nil")
    expect("24-1 note", SessionControlText.lengthNote(String(repeating: "a", count: 1834)) ?? "nil", "1834 / 2000")
    expect("24-1 too long", SessionControlText.lengthNote(String(repeating: "a", count: 2001)) ?? "nil", L("2001 / 2000 – too long to send", "2001 / 2000 – zu lang zum Senden"))
    expect("24-1 exactly the most", SessionControlText.canSend(String(repeating: "ä", count: 2000)), true)
    expect("24-1 over", SessionControlText.canSend(String(repeating: "a", count: 2001)), false)
    expect("24-1 blank", SessionControlText.canSend("  \n "), false)
    expect("24-1 trimmed", SessionControlText.messageLength("  hi \n"), 2)
}

@MainActor func suite_round24_newest() {
    // 2: latest started first, the stuck ones on top, sessions without a start last.
    let old = controlSession20("old", extra: #","startedAt":1000"#)
    let new = controlSession20("new", extra: #","startedAt":5000"#)
    let none = controlSession20("none")
    let stuck = controlSession("s", state: "working", stuck: true)
    expect("24-2 newest first", SessionControlText.byStart([none, old, stuck, new]).map(\.session), ["s", "new", "old", "none"])
    expect("24-2 picker", SessionControlText.ordered([old, new], by: "new").map(\.session), ["new", "old"])
}

@MainActor func suite_round24_next() {
    // 3: the waiting session idle longest; none when nothing waits.
    let short = controlSession("short", state: "waiting", idleS: 120)
    let long = controlSession("long", state: "waiting", idleS: 900)
    let busy = controlSession("busy", state: "working", idleS: 5000)
    expect("24-3 longest", SessionControlText.longestWaiting([short, busy, long])?.session ?? "nil", "long")
    expect("24-3 none waits", SessionControlText.longestWaiting([busy])?.session ?? "nil", "nil")
}

@MainActor func suite_round24_menu() {
    // 4: up to three, stuck first, then waiting by longest idle.
    let s = controlSession("s", state: "working", stuck: true)
    let w1 = controlSession("w1", state: "waiting", idleS: 120), w2 = controlSession("w2", state: "waiting", idleS: 720)
    let w3 = controlSession("w3", state: "waiting", idleS: 60), busy = controlSession("b", state: "working")
    let lines = SessionControlText.menuLines([busy, w1, s, w2, w3])
    expect("24-4 three", lines.count, 3)
    expect("24-4 stuck first", lines.first ?? "nil", L("shop – hangs", "shop – hängt"))
    expect("24-4 longest waiting next", lines.dropFirst().first ?? "nil", L("shop – waits 12 min", "shop – wartet seit 12 min"))
    expect("24-4 nothing to say", SessionControlText.menuLines([busy]).count, 0)
    // Two sessions in one folder give the same text: the menu tells them apart by session.
    let twin1 = controlSession("t1", state: "waiting", idleS: 300), twin2 = controlSession("t2", state: "waiting", idleS: 300)
    expect("24-4 same text twice", Set(SessionControlText.menuLines([twin1, twin2])).count, 1)
    expect("24-4 one identity each", Set(SessionControlText.menuItems([twin1, twin2]).map(\.id)).count, 2)
}

@MainActor func suite_round24_handed() {
    // 5: the handed-over lines with a heading; nothing for no lines.
    expect("24-5 copy", SessionControlText.handedCopy(folder: "shop", lines: ["10:02 · send · Run the tests."]),
           L("Handed over to shop:", "An shop übergeben:") + "\n10:02 · send · Run the tests.")
    expect("24-5 nothing", SessionControlText.handedCopy(folder: "shop", lines: []), "")
}

@MainActor func suite_round24_pause() {
    // 6: paused until a time in the future; 0 or a past time is not paused.
    let now = Date(timeIntervalSince1970: 100_000)
    expect("24-6 paused", SessionControlText.isPaused(until: 103_600, now: now), true)
    expect("24-6 not set", SessionControlText.isPaused(until: 0, now: now), false)
    expect("24-6 over", SessionControlText.isPaused(until: 99_000, now: now), false)
    let t = uiTime(Date(timeIntervalSince1970: 103_600))
    expect("24-6 text", SessionControlText.pauseText(until: 103_600, now: now) ?? "nil", L("Notifications paused until \(t)", "Mitteilungen pausiert bis \(t)"))
    expect("24-6 no text when not paused", SessionControlText.pauseText(until: 0, now: now) ?? "nil", "nil")
}

@MainActor func suite_round24_long() {
    // 7: a hint from eight hours on; nothing before, nothing without a start.
    let s = controlSession20("a", extra: #","startedAt":1000"#)
    expect("24-7 before", SessionControlText.longHint(s, now: Date(timeIntervalSince1970: 1000 + 7 * 3600)) ?? "nil", "nil")
    expect("24-7 after nine hours", SessionControlText.longHint(s, now: Date(timeIntervalSince1970: 1000 + 9 * 3600)) ?? "nil",
           L("Running for 9 h – maybe time to start afresh", "Läuft seit 9 h – vielleicht neu beginnen"))
    expect("24-7 no start", SessionControlText.longHint(controlSession20("b"), now: Date()) ?? "nil", "nil")
    // The context of the last answer counts, not the hours, once it is known.
    let tail = Data(#"""
    cut off"}
    {"type":"assistant","message":{"model":"claude-x","usage":{"input_tokens":10,"cache_read_input_tokens":200000,"cache_creation_input_tokens":500}}}
    {"type":"assistant","isSidechain":true,"message":{"model":"claude-x","usage":{"input_tokens":1}}}
    {"type":"assistant","message":{"model":"<synthetic>","usage":{"input_tokens":2}}}
    {"type":"user","message":{"content":"next"}}
    """#.utf8)
    expect("context: the last answer's input and cache", SessionContext.tokens(tail: tail) ?? -1, 200510)
    let full = s.with(SessionContext(tokens: 200510, max: 200000, size: 1)), fresh = s.with(SessionContext(tokens: 100, max: 200000, size: 1))
    expect("context: over the limit is long at once", SessionControlText.longHint(full, now: Date(timeIntervalSince1970: 1001)) != nil, true)
    expect("context: a small one is not long after nine hours", SessionControlText.longHint(fresh, now: Date(timeIntervalSince1970: 1000 + 9 * 3600)) ?? "nil", "nil")
}

@MainActor func suite_round24_path() {
    // 8: the folder path, never in demo mode.
    expect("24-8 path", SessionControlText.copyablePath(controlSession20("a"), demo: false) ?? "nil", "/w/shop")
    expect("24-8 demo", SessionControlText.copyablePath(controlSession20("a"), demo: true) ?? "nil", "nil")
}
