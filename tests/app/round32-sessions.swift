// Tests for the ideas of round 32 (docs/IDEEN-32-app.md), sessions window.

import Foundation

@MainActor func suite_round32_numbers() {
    // 1: steps>N and cpu>N.
    let busy = controlSession20("b", extra: #","tools":80,"cpu":150"#), calm = controlSession20("c", extra: #","tools":10,"cpu":20"#)
    expect("32-1 steps", [busy, calm].filter { SessionControlText.matches($0, "steps>50") }.map(\.session), ["b"])
    expect("32-1 cpu", [busy, calm].filter { SessionControlText.matches($0, "CPU>100") }.map(\.session), ["b"])
    expect("32-1 no number", SessionControlText.numberToken("steps>many", "steps>") == nil, true)
    expect("32-1 number", SessionControlText.numberToken("steps>12", "steps>") ?? -1, 12.0)
}

@MainActor func suite_round32_bash() {
    // 2: a Bash call runs now.
    let runs = controlSession("r", state: "working", bash: "npm test"), idle = controlSession("i", state: "working")
    expect("32-2 is:bash", [runs, idle].filter { SessionControlText.matches($0, "is:bash") }.map(\.session), ["r"])
}

@MainActor func suite_round32_searches() {
    // 3: newest first, each once, five at most, no empty or secret ones.
    expect("32-3 first", SessionControlText.rememberSearch(" is:stuck ", history: ""), "is:stuck")
    expect("32-3 on top, once", SessionControlText.rememberSearch("shop", history: "is:stuck\nshop"), "shop\nis:stuck")
    expect("32-3 five", SessionControlText.searchList(SessionControlText.rememberSearch("f", history: "a\nb\nc\nd\ne")), ["f", "a", "b", "c", "d"])
    expect("32-3 empty", SessionControlText.rememberSearch("  ", history: "a"), "a")
    expect("32-3 secret", SessionControlText.rememberSearch("ghp_abcdefghijklmnopqrstuvwxyz0123", history: "a"), "a")
}

@MainActor func suite_round32_memory() {
    // 4: most memory first, stuck on top, none last.
    let small = controlSession20("s", extra: #","mb":500,"cpu":300"#), big = controlSession20("b", extra: #","mb":4000,"cpu":10"#)
    let none = controlSession20("n"), stuck = controlSession("x", state: "working", stuck: true)
    expect("32-4 order", SessionControlText.ordered([small, none, stuck, big], by: "memory").map(\.session), ["x", "b", "s", "n"])
}

@MainActor func suite_round32_hideone() {
    // 5: one hidden line, the others stay.
    let a = controlSession("a", state: "ended"), b = controlSession("b", state: "ended")
    expect("32-5 one hidden", SessionControlText.unhiddenEnded([a, b], hidden: ["a"]).map(\.session), ["b"])
}

@MainActor func suite_round32_memorynotify() {
    // 6: only the step from under to over; not the first look, not twice in a row.
    expect("32-6 first look", SessionControlText.memoryCrossed(was: nil, now: true).announce, false)
    expect("32-6 crossing", SessionControlText.memoryCrossed(was: false, now: true).announce, true)
    expect("32-6 still over", SessionControlText.memoryCrossed(was: true, now: true).announce, false)
    expect("32-6 remembers", SessionControlText.memoryCrossed(was: true, now: false).heavy, false)
}

@MainActor func suite_round32_sentcopy() {
    // 7: the whole text, trimmed, secrets masked.
    expect("32-7 text", SessionControlText.sentCopy("  What is the status?\n") ?? "nil", "What is the status?")
    expect("32-7 masked", SessionControlText.sentCopy("use ghp_abcdefghijklmnopqrstuvwxyz0123") ?? "nil", "use [GITHUB TOKEN]")
    expect("32-7 empty", SessionControlText.sentCopy(" ") ?? "nil", "nil")
}

@MainActor func suite_round32_sortkeys() {
    // 8: step through the orders, wrapping; every order the list knows.
    expect("32-8 next", SessionControlText.nextSort("folder", by: 1), "idle")
    expect("32-8 wraps", SessionControlText.nextSort("memory", by: 1), "folder")
    expect("32-8 back wraps", SessionControlText.nextSort("folder", by: -1), "memory")
    expect("32-8 unknown", SessionControlText.nextSort("x", by: 1), "folder")
    expect("32-8 listed", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys.hasPrefix("⌘]") }.count, 1)
}

@MainActor func suite_round32_totalscount() {
    // 9: the totals line starts with the number of sessions.
    expect("32-9 prefix", SessionControlText.totalsPrefix(4), L("4 sessions: ", "4 Sitzungen: "))
    let a = controlSession20("a", extra: #","cpu":10"#), b = controlSession20("b", extra: #","cpu":10"#), c = controlSession20("c")
    expect("32-9 counts all", SessionControlText.totals([a, b, c])?.hasPrefix(SessionControlText.totalsPrefix(3)) ?? false, true)
}

@MainActor func suite_round32_titlepaused() {
    // 10: paused in the title, after stuck and asking.
    let base = L("Claude Code sessions", "Claude-Code-Sitzungen")
    expect("32-10 paused", SessionControlText.windowTitle([controlSession("a")], paused: true), base + " – " + L("notifications paused", "Mitteilungen pausiert"))
    expect("32-10 stuck first", SessionControlText.windowTitle([controlSession("a", state: "working", stuck: true)], paused: true),
           base + " – " + L("1 stuck", "1 hängt"))
    expect("32-10 not paused", SessionControlText.windowTitle([controlSession("a")]), base)
}
