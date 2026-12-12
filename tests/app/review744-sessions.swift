import Foundation

@MainActor func suite_review744() {
    // A failed tool call has words of its own in the tooltip.
    expect("744 failure event", SessionControlText.eventText("PostToolUseFailure") ?? "nil",
           L("Last: a tool call failed", "Zuletzt: ein Werkzeugaufruf ist fehlgeschlagen"))
    // Ask all to stop: the count, and each one not asked with its error.
    let all = SessionControlText.stopAllSummary(asked: 2, total: 2, failed: [])
    expect("744 all asked", all, L("2 of 2 sessions were asked to stop and report.", "2 von 2 Sitzungen sollen anhalten und berichten."))
    let some = SessionControlText.stopAllSummary(asked: 1, total: 2, failed: [(folder: "shop", error: "inbox not writable")])
    expect("744 failure kept", some.contains("inbox not writable"), true)
    expect("744 failure named", some.contains("shop"), true)
    expect("744 two lines", some.components(separatedBy: "\n").count, 2)
    let none = SessionControlText.stopAllSummary(asked: 0, total: 2, failed: [(folder: "a", error: "x"), (folder: "b", error: "y")])
    expect("744 none asked", none.hasPrefix(L("0 of 2", "0 von 2")), true)
    expect("744 none: both listed", none.components(separatedBy: "\n").count, 3)
}
