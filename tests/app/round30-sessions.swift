// Tests for the ideas of round 30 (docs/IDEEN-30-app.md), sessions window and main list.

import Foundation

@MainActor func suite_round30_named() {
    // 1: is:named, from the own name the list passes (nil in demo mode).
    let a = controlSession("a"), b = controlSession("b")
    let labels = ["a": "Login rework"]
    expect("30-1 named", [a, b].filter { SessionControlText.matches($0, "is:named", label: SessionControlText.label($0, labels: labels, demo: false)) }.map(\.session), ["a"])
    expect("30-1 demo", [a, b].filter { SessionControlText.matches($0, "is:named", label: SessionControlText.label($0, labels: labels, demo: true)) }.count, 0)
}

@MainActor func suite_round30_dir() {
    // 2: dir: looks only at the folder (the helpers' sessions run in /w/shop).
    let s = controlSession("a", state: "working", bash: "npm run shopify")
    expect("30-2 folder part", SessionControlText.matches(s, "dir:sho"), true)
    expect("30-2 not the command", SessionControlText.matches(s, "dir:shopify"), false)
    expect("30-2 empty", SessionControlText.matches(s, "dir:"), false)
}

@MainActor func suite_round30_age() {
    // 3: the oldest first, stuck on top, none last.
    let old = controlSession20("o", extra: #","startedAt":100"#), young = controlSession20("y", extra: #","startedAt":900"#)
    let none = controlSession20("n"), stuck = controlSession("s", state: "working", stuck: true)
    expect("30-3 order", SessionControlText.ordered([young, none, stuck, old], by: "old").map(\.session), ["s", "o", "y", "n"])
}

@MainActor func suite_round30_endedtitle() {
    // 4: the count from two on.
    expect("30-4 one", SessionControlText.endedTitle(1), L("Just ended", "Gerade beendet"))
    expect("30-4 three", SessionControlText.endedTitle(3), L("Just ended (3)", "Gerade beendet (3)"))
}

@MainActor func suite_round30_cpuhelp() {
    // 5: the cores behind over 100 % CPU.
    let base = L("The session and everything that runs under it", "Die Sitzung und alles, was unter ihr läuft")
    expect("30-5 low", SessionControlText.usageHelp(controlSession20("a", extra: #","cpu":80"#)), base)
    expect("30-5 high", SessionControlText.usageHelp(controlSession20("a", extra: #","cpu":240"#)),
           base + L(" – over 100 % CPU means more than one core: about 3 now", " – über 100 % CPU heißt mehr als ein Kern: gerade etwa 3"))
}

@MainActor func suite_round30_running() {
    // 6: folder and command per line, secrets masked; nil when none runs.
    let a = controlSession("a", state: "working", bash: "npm test"), b = controlSession("b", state: "working")
    let key = controlSession("k", state: "working", bash: "echo ghp_abcdefghijklmnopqrstuvwxyz0123")
    expect("30-6 one", SessionControlText.runningText([a, b]) ?? "nil", "shop: npm test")
    expect("30-6 masked", SessionControlText.runningText([key]) ?? "nil", "shop: echo [GITHUB TOKEN]")
    expect("30-6 none", SessionControlText.runningText([b]) ?? "nil", "nil")
    // Background commands: the hook cleared `bash`, the measured calls still run; the same command is listed once.
    let bg = controlSession("g", state: "working", calls: #"[{"pid":7,"ageS":90,"procs":2,"command":"npm run dev"}]"#)
    expect("30-6 calls", SessionControlText.runningText([bg]) ?? "nil", "shop: npm run dev")
    let both = controlSession("h", state: "working", bash: "npm test",
                              calls: #"[{"pid":7,"ageS":90,"procs":1,"command":"npm test"},{"pid":8,"ageS":300,"procs":1,"command":"npm run dev"}]"#)
    expect("30-6 once", SessionControlText.runningText([both]) ?? "nil", "shop: npm test\nshop: npm run dev")
}

@MainActor func suite_round30_notifyname() {
    // 7: the own name, else the folder; never the own name in demo mode.
    let a = controlSession("a")
    expect("30-7 own name", SessionControlText.notifyName(a, labels: ["a": "Login rework"], demo: false), "Login rework")
    expect("30-7 folder", SessionControlText.notifyName(a, labels: [:], demo: false), "shop")
    expect("30-7 demo", SessionControlText.notifyName(a, labels: ["a": "Login rework"], demo: true) == "Login rework", false)
}

@MainActor func suite_round30_pinnedmuted() {
    // 8: is:pinned and is:muted, from what the list passes; also counted next to the search.
    let a = controlSession("a"), b = controlSession("b")
    expect("30-8 pinned", SessionControlText.matches(a, "is:pinned", pinned: true), true)
    expect("30-8 not pinned", SessionControlText.matches(a, "is:pinned"), false)
    expect("30-8 muted", SessionControlText.matches(a, "is:muted", muted: true), true)
    expect("30-8 count", SessionControlText.searchCount([a, b], "is:pinned", labels: [:], demo: false, pinned: ["b"]) ?? "nil", L("1 of 2", "1 von 2"))
}

@MainActor func suite_round30_commitskey() {
    // 9: the toast, and the key in the shortcut sheet once.
    expect("30-9 toast", ListKeys.commitsToast(name: "shop"), L("Waiting commits of shop copied", "Wartende Commits von shop kopiert"))
    expect("30-9 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘V" }.count, 1)
}

@MainActor func suite_round30_errorkey() {
    // 10: only a failed deploy with a message; masked as in the menu.
    var failed = item(.vercel); failed.state = .failed("Build failed with ghp_abcdefghijklmnopqrstuvwxyz0123")
    expect("30-10 masked", ListKeys.errorText(failed) ?? "nil", "app: Build failed with [GITHUB TOKEN]")
    var empty = item(.vercel); empty.state = .failed("")
    expect("30-10 no message", ListKeys.errorText(empty) ?? "nil", "nil")
    expect("30-10 not failed", ListKeys.errorText(item(.vercel)) ?? "nil", "nil")
    expect("30-10 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘L" }.count, 1)
}
