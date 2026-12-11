// Tests for the ideas of round 29 (docs/IDEEN-29-app.md), sessions window and main list.

import Foundation

@MainActor func suite_round29_tokens() {
    // 1: is:asking and is:quiet.
    let asks = controlSession20("a", extra: #","asking":{"kind":"permission","since":1},"askingS":60"#)
    let quiet = controlSession("q", state: "working", idleS: 9000), busy = controlSession("b", state: "working", idleS: 10)
    expect("29-1 is:asking", [asks, quiet, busy].filter { SessionControlText.matches($0, "is:asking") }.map(\.session), ["a"])
    expect("29-1 is:quiet", [asks, quiet, busy].filter { SessionControlText.matches($0, "is:quiet") }.map(\.session), ["q"])
}

@MainActor func suite_round29_tool() {
    // 2: tool:<name>, the whole name, case ignored.
    let bash = controlSession("b", lastTool: "Bash"), edit = controlSession("e", lastTool: "Edit"), none = controlSession("n")
    expect("29-2 tool:bash", [bash, edit, none].filter { SessionControlText.matches($0, "tool:bash") }.map(\.session), ["b"])
    expect("29-2 case", [bash, edit, none].filter { SessionControlText.matches($0, "TOOL:Edit") }.map(\.session), ["e"])
    expect("29-2 not a part", SessionControlText.matches(bash, "tool:ba"), false)
    expect("29-2 empty", SessionControlText.matches(bash, "tool:"), false)
}

@MainActor func suite_round29_steps() {
    // 3: most steps first, stuck on top, none last.
    let few = controlSession20("f", extra: #","tools":3"#), many = controlSession20("m", extra: #","tools":40"#)
    let none = controlSession20("n"), stuck = controlSession("s", state: "working", stuck: true)
    expect("29-3 order", SessionControlText.ordered([few, none, stuck, many], by: "steps").map(\.session), ["s", "m", "f", "n"])
}

@MainActor func suite_round29_resumeall() {
    // 4: one resume command per line; nil when there is none.
    let a = controlSession20("a1", state: "ended"), b = controlSession20("b2", state: "ended")
    let bad = controlSession20("x y", state: "ended")
    expect("29-4 two lines", SessionControlText.resumeAll([a, bad, b]) ?? "nil",
           (SessionControlText.resumeCommand(a) ?? "") + "\n" + (SessionControlText.resumeCommand(b) ?? ""))
    expect("29-4 none", SessionControlText.resumeAll([bad]) ?? "nil", "nil")
}

@MainActor func suite_round29_stepstotal() {
    // 5: the steps added up in the totals line.
    let a = controlSession20("a", extra: #","cpu":100,"mb":1024,"tools":300"#), b = controlSession20("b", extra: #","cpu":20,"mb":1024,"tools":40"#)
    expect("29-5 steps", SessionControlText.totals([a, b]) ?? "nil",
           L("All sessions: ", "Alle Sitzungen: ") + "CPU 120 % · " + PerfText.gb(2048) + " · " + L("340 steps", "340 Schritte"))
}

@MainActor func suite_round29_endedtool() {
    // 6: the last step before the end.
    let e = controlSession("e", state: "ended", lastTool: "Bash"), n = controlSession("n", state: "ended")
    expect("29-6 tool", SessionControlText.endedTool(e) ?? "nil", L(" · last Bash", " · zuletzt Bash"))
    expect("29-6 none", SessionControlText.endedTool(n) ?? "nil", "nil")
    let now = Date(timeIntervalSince1970: 61)
    expect("29-6 full", SessionControlText.endedFull(e, now: now), SessionControlText.endedLine(e, now: now) + L(" · last Bash", " · zuletzt Bash"))
}

@MainActor func suite_round29_count() {
    // 7: "1 of 2" with a search, nil without.
    let a = controlSession("a", lastTool: "Bash"), b = controlSession("b", lastTool: "Edit")
    expect("29-7 count", SessionControlText.searchCount([a, b], "tool:bash", labels: [:], demo: false) ?? "nil", L("1 of 2", "1 von 2"))
    expect("29-7 own name", SessionControlText.searchCount([a, b], "login", labels: ["b": "Login rework"], demo: false) ?? "nil", L("1 of 2", "1 von 2"))
    expect("29-7 no search", SessionControlText.searchCount([a, b], "  ", labels: [:], demo: false) ?? "nil", "nil")
}

@MainActor func suite_round29_unpin() {
    // 8: only running pinned sessions count; the question says how many.
    let a = controlSession("a"), b = controlSession("b"), e = controlSession("e", state: "ended")
    expect("29-8 count", SessionControlText.pinnedCount([a, b], pinned: ["a", "gone", "e"]), 1)
    expect("29-8 ended not counted", SessionControlText.pinnedCount([a, b, e].filter(\.live), pinned: ["a", "b", "e"]), 2)
    expect("29-8 question", SessionControlText.unpinAllQuestion(3), L("Unpin all 3 pinned sessions?", "Alle 3 angehefteten Sitzungen lösen?"))
}

@MainActor func suite_round29_critical() {
    // 9: the toast after ⌥⌘X, and the key in the shortcut sheet once.
    expect("29-9 on", ListKeys.criticalToast(name: "shop", critical: true), L("shop is critical: type its name to go live", "shop ist kritisch: zum Live-Schalten Namen tippen"))
    expect("29-9 off", ListKeys.criticalToast(name: "shop", critical: false), L("shop is no longer critical", "shop ist nicht mehr kritisch"))
    expect("29-9 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘X" }.count, 1)
}

@MainActor func suite_round29_dashboard() {
    // 10: Render by its address, Vercel through the script.
    expect("29-10 render", ListKeys.dashboard(item(.render)) == .address(URL(string: "https://dashboard.render.com/web/srv-1")!), true)
    expect("29-10 vercel", ListKeys.dashboard(item(.vercel)) == .vercel, true)
    expect("29-10 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⇧⌥⌘D" }.count, 1)
    // Keys the system or the palette's global hot key take before the window sees them are never listed as the app's.
    let taken: Set<String> = ["⌥⌘D", "⌥⌘K", "⌥⌘H", "⌥⌘M", "⌥⌘W", "⌥⌘Esc"]
    expect("29-10 no system or global key in the shortcut list", ShortcutCatalog.groups.flatMap(\.entries).filter { taken.contains($0.keys) }.map(\.keys), [String]())
}
