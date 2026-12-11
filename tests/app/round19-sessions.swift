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

@MainActor func suite_round19_search() {
    // 2: the search over folder, state and command.
    let s = controlSession("a", state: "working", lastTool: "Edit", bash: "npm test")
    expect("19-2 empty search keeps all", SessionControlText.matches(s, "  "), true)
    expect("19-2 folder, any case", SessionControlText.matches(s, "SHOP"), true)
    expect("19-2 command", SessionControlText.matches(s, "npm"), true)
    expect("19-2 state", SessionControlText.matches(s, "working"), true)
    expect("19-2 every word must appear", SessionControlText.matches(s, "shop cargo"), false)
    expect("19-2 two words", SessionControlText.matches(s, "test shop"), true)
}

@MainActor func suite_round19_sort() {
    // 3: longest idle first, the stuck ones on top, no time last.
    let a = controlSession("a", idleS: 60), b = controlSession("b", idleS: 900), c = controlSession("c", idleS: nil),
        d = controlSession("d", idleS: 30, stuck: true)
    expect("19-3 order", SessionControlText.byIdle([a, b, c, d]).map(\.session), ["d", "b", "a", "c"])
    expect("19-3 same time: by session", SessionControlText.byIdle([controlSession("y"), controlSession("x")]).map(\.session), ["x", "y"])
}

@MainActor func suite_round19_waiting() {
    // 4: a waiting session idle for 10 minutes or more gets a hint.
    expect("19-4 hint", SessionControlText.waitingHint(controlSession(idleS: 720)), L("Waiting for you for 12 min", "Wartet seit 12 min auf dich"))
    expect("19-4 not yet", SessionControlText.waitingHint(controlSession(idleS: 599)), nil as String?)
    expect("19-4 working", SessionControlText.waitingHint(controlSession(state: "working", idleS: 900)), nil as String?)
    expect("19-4 stuck", SessionControlText.waitingHint(controlSession(idleS: 900, stuck: true)), nil as String?)
    expect("19-4 no time", SessionControlText.waitingHint(controlSession(idleS: nil)), nil as String?)
}

@MainActor func suite_round19_secret() {
    // 5: a message that looks like a key is flagged; a plain one is not.
    expect("19-5 bearer flagged", SessionControlText.looksSecret("use Authorization: Bearer abc.def-123456 for it"), true)
    expect("19-5 plain text", SessionControlText.looksSecret("Run the tests and report the result."), false)
    expect("19-5 no template is flagged", SessionControlText.templates.contains { SessionControlText.looksSecret($0) }, false)
}
