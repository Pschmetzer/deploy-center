// App tests: round 20 (app), the main window (docs/IDEEN-20-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round20_main() {
    // 9: the list as Markdown.
    var f = failedItem(); f.lastAt = Date(timeIntervalSince1970: 1_000)
    var w = item(.render, changed: true, commits: 2); w.lastAt = Date(timeIntervalSince1970: 1_000)
    let lines = ListMarkdown.text([f, w]).components(separatedBy: "\n")
    expect("20-9 two lines", lines.count, 2)
    expect("20-9 failed row", lines[0], "- **app** · Vercel · " + L("failed", "fehlgeschlagen"))
    expect("20-9 waiting row", lines[1], "- **app** · Render · " + L("changes waiting", "Änderungen warten"))
    expect("20-9 empty list", ListMarkdown.text([]), "")
}

@MainActor func suite_round20_escape() {
    // 10: Esc clears only when something is set.
    expect("20-10 search set", EscapeClear.applies(search: "is:failed", onlyChanged: false), true)
    expect("20-10 changed only", EscapeClear.applies(search: "", onlyChanged: true), true)
    expect("20-10 nothing set", EscapeClear.applies(search: "  ", onlyChanged: false), false)
    expect("20-10 listed in the shortcut sheet", ShortcutCatalog.groups.flatMap(\.entries).contains { $0.keys == "⎋" }, true)
}
