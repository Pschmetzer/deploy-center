// Tests for the ideas of round 30 (docs/IDEEN-30-app.md), sessions window and main list.

import Foundation

@MainActor func suite_round30_named() {
    // 1: is:named, from the own name the list passes (nil in demo mode).
    let a = controlSession("a"), b = controlSession("b")
    let labels = ["a": "Login rework"]
    expect("30-1 named", [a, b].filter { SessionControlText.matches($0, "is:named", label: SessionControlText.label($0, labels: labels, demo: false)) }.map(\.session), ["a"])
    expect("30-1 demo", [a, b].filter { SessionControlText.matches($0, "is:named", label: SessionControlText.label($0, labels: labels, demo: true)) }.count, 0)
}
