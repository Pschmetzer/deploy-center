// App tests: round 26 (app), the main window (docs/IDEEN-26-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round26_main() {
    // 9: ⌥⌘U shows the waiting commits only when commits wait.
    expect("26-9 waiting", ListKeys.waitingCommitsURL(item(changed: true))?.absoluteString ?? "nil", "https://github.com/me/app/compare/a...main")
    expect("26-9 nothing waits", ListKeys.waitingCommitsURL(item(changed: false))?.absoluteString ?? "nil", "nil")
    expect("26-9 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘U" }.count, 1)
}
