// Tests for the ideas of round 31 (docs/IDEEN-31-app.md), sessions window and main list.

import Foundation

@MainActor func suite_round31_tokens() {
    // 1: is:heavy and is:unread.
    let heavy = controlSession20("h", extra: #","cpu":250"#), unread = controlSession20("u", pending: true), calm = controlSession20("c")
    expect("31-1 is:heavy", [heavy, unread, calm].filter { SessionControlText.matches($0, "is:heavy") }.map(\.session), ["h"])
    expect("31-1 is:unread", [heavy, unread, calm].filter { SessionControlText.matches($0, "is:unread") }.map(\.session), ["u"])
}
