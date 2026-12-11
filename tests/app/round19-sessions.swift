// App tests: round 19 (app), the Claude Code sessions window (docs/IDEEN-19-app.md). Called from tests/app/main.swift.
// `controlSession(...)` comes from round18-sessions.swift.

import AppKit

@MainActor func suite_round19_sessions() {
    // 1: counts in the title; a stuck session counts only as stuck.
    let s = [controlSession("a", state: "working"), controlSession("b", state: "working"), controlSession("c", state: "waiting"),
             controlSession("d", state: "working", stuck: true)]
    expect("19-1 counts", SessionControlText.counts(s),
           L("2 working · 1 waiting · 1 stuck", "2 arbeiten · 1 wartet · 1 hängt"))
    expect("19-1 only waiting", SessionControlText.counts([controlSession("a"), controlSession("b")]), L("2 waiting", "2 warten"))
    expect("19-1 none", SessionControlText.counts([]), "")
}
