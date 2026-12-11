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
    expect("19-4 hint", SessionControlText.waitingHint(controlSession(idleS: 720)) ?? "nil", L("Waiting for you for 12 min", "Wartet seit 12 min auf dich"))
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

@MainActor func suite_round19_sent() {
    // 6: the last message sent, one line, masked and cut.
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    expect("19-6 just now", SessionControlText.sentNote("Hi", at: t0, now: t0), L("Sent just now", "Gerade gesendet") + ": Hi")
    expect("19-6 minutes", SessionControlText.sentNote("Run the tests\nand report", at: t0, now: t0.addingTimeInterval(120)),
           L("Sent 2 min ago", "Gesendet vor 2 min") + ": Run the tests and report")
    let long = String(repeating: "a", count: 80)
    expect("19-6 cut at 60", SessionControlText.sentNote(long, at: t0, now: t0).hasSuffix(String(repeating: "a", count: 60) + "…"), true)
    expect("19-6 masked", SessionControlText.sentNote("Authorization: Bearer abc.def-123456", at: t0, now: t0).contains("abc.def"), false)
}

@MainActor func suite_round19_report() {
    // 7: the report: a title with the counts, one line per session, no session ID and no full path.
    let r = SessionControlText.report([controlSession("aaaa1111", state: "working", bash: "npm test"), controlSession("bbbb2222", idleS: 120)])
    let lines = r.components(separatedBy: "\n")
    expect("19-7 three lines", lines.count, 3)
    expect("19-7 title", lines[0], L("Claude Code sessions", "Claude-Code-Sitzungen") + " (" + L("1 working · 1 waiting", "1 arbeitet · 1 wartet") + ")")
    expect("19-7 running command", lines[1].contains("npm test") && lines[1].hasPrefix("- **"), true)
    expect("19-7 no session ID", r.contains("aaaa1111"), false)
    expect("19-7 no full path", r.contains("/w/"), false)
}

@MainActor func suite_round19_ended() {
    // 8: ended or gone in the last 10 minutes (the helper's lastAt is 1), live ones never.
    let ended = controlSession("e", state: "ended"), gone = controlSession("g", state: "gone"), live = controlSession("l")
    let soon = Date(timeIntervalSince1970: 1 + 180), later = Date(timeIntervalSince1970: 1 + 601)
    expect("19-8 ended and gone, not live", Set(SessionControlText.recentlyEnded([ended, gone, live], now: soon).map(\.session)), Set(["e", "g"]))
    expect("19-8 older than 10 min", SessionControlText.recentlyEnded([ended], now: later).count, 0)
    expect("19-8 ended line", SessionControlText.endedLine(ended, now: soon), "shop · " + L("ended 3 min ago", "beendet vor 3 min"))
    expect("19-8 gone line", SessionControlText.endedLine(gone, now: soon),
           "shop · " + L("gone 3 min ago (its process no longer runs)", "weg seit 3 min (ihr Prozess läuft nicht mehr)"))
}
