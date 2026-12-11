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
