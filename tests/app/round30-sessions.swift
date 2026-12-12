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
