// Tests for the ideas of round 31 (docs/IDEEN-31-app.md), sessions window and main list.

import Foundation

@MainActor func suite_round31_tokens() {
    // 1: is:heavy and is:unread.
    let heavy = controlSession20("h", extra: #","cpu":250"#), unread = controlSession20("u", pending: true), calm = controlSession20("c")
    expect("31-1 is:heavy", [heavy, unread, calm].filter { SessionControlText.matches($0, "is:heavy") }.map(\.session), ["h"])
    expect("31-1 is:unread", [heavy, unread, calm].filter { SessionControlText.matches($0, "is:unread") }.map(\.session), ["u"])
}

@MainActor func suite_round31_stale() {
    // 2: unread for 10 minutes.
    let fresh = controlSession20("f", pending: true, extra: #","pendingS":120"#), old = controlSession20("o", pending: true, extra: #","pendingS":720"#)
    expect("31-2 fresh", SessionControlText.pendingStale(fresh), false)
    expect("31-2 old", SessionControlText.pendingStale(old), true)
    expect("31-2 help", SessionControlText.pendingHelp(old), L("Unread for over 10 minutes: the session takes no step. It reads the message at its next one.",
                                                                "Seit über 10 Minuten ungelesen: die Sitzung macht keinen Schritt. Sie liest die Nachricht beim nächsten."))
}
