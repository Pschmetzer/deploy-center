// App tests: round 26 (app), the main window (docs/IDEEN-26-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round26_main() {
    // 9: ⌥⌘U shows the waiting commits only when commits wait.
    expect("26-9 waiting", ListKeys.waitingCommitsURL(item(changed: true))?.absoluteString ?? "nil", "https://github.com/me/app/compare/a...main")
    expect("26-9 nothing waits", ListKeys.waitingCommitsURL(item(changed: false))?.absoluteString ?? "nil", "nil")
    expect("26-9 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘U" }.count, 1)

    // 10: ⌥⌘I copies the live commit where the menu offers it.
    expect("26-10 sha", ListKeys.liveSha(item(last: "abcdef1234"), demo: false) ?? "nil", "abcdef1234")
    expect("26-10 demo", ListKeys.liveSha(item(last: "abcdef1234"), demo: true) ?? "nil", "nil")
    expect("26-10 none", ListKeys.liveSha(item(last: nil), demo: false) ?? "nil", "nil")
    expect("26-10 toast", ListKeys.shaToast(name: "shop", sha: "abcdef1234"), L("Live commit of shop copied: abcdef1", "Live-Commit von shop kopiert: abcdef1"))
    expect("26-10 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘I" }.count, 1)
}
