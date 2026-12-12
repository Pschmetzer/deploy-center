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
