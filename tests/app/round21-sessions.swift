// App tests: round 21 (app), the Claude Code sessions window (docs/IDEEN-21-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift.

import AppKit

@MainActor func suite_round21_sessions() {
    // 1: a permission question open for 5 minutes is announced once per session and question.
    let asks = { (since: Int, secs: Int) in controlSession20(extra: #","asking":{"kind":"permission","since":\#(since)},"askingS":\#(secs)"#) }
    let r1 = SessionControlText.newlyAsking([asks(100, 400)], seen: [])
    expect("21-1 announced", r1.announce.count, 1)
    expect("21-1 not twice", SessionControlText.newlyAsking([asks(100, 460)], seen: r1.keep).announce.count, 0)
    expect("21-1 a new question is news", SessionControlText.newlyAsking([asks(900, 400)], seen: r1.keep).announce.count, 1)
    expect("21-1 under 5 min", SessionControlText.newlyAsking([asks(100, 200)], seen: []).announce.count, 0)
    expect("21-1 input is no permission question",
           SessionControlText.newlyAsking([controlSession20(extra: #","asking":{"kind":"input","since":1},"askingS":900"#)], seen: []).announce.count, 0)
    expect("21-1 answered: forgotten", SessionControlText.newlyAsking([controlSession20()], seen: r1.keep).keep.isEmpty, true)
}
