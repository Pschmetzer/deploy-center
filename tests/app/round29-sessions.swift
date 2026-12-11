// Tests for the ideas of round 29 (docs/IDEEN-29-app.md), sessions window and main list.

import Foundation

@MainActor func suite_round29_tokens() {
    // 1: is:asking and is:quiet.
    let asks = controlSession20("a", extra: #","asking":{"kind":"permission","since":1},"askingS":60"#)
    let quiet = controlSession("q", state: "working", idleS: 9000), busy = controlSession("b", state: "working", idleS: 10)
    expect("29-1 is:asking", [asks, quiet, busy].filter { SessionControlText.matches($0, "is:asking") }.map(\.session), ["a"])
    expect("29-1 is:quiet", [asks, quiet, busy].filter { SessionControlText.matches($0, "is:quiet") }.map(\.session), ["q"])
}
