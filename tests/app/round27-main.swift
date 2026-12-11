// App tests: round 27 (app), the main window (docs/IDEEN-27-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round27_main() {
    // 9: ⌥⌘A copies the repo address; not in demo mode, not without a repo.
    expect("27-9 address", ListKeys.repoAddress(item(), demo: false) ?? "nil", "https://github.com/me/app")
    expect("27-9 demo", ListKeys.repoAddress(item(), demo: true) ?? "nil", "nil")
    expect("27-9 no repo", ListKeys.repoAddress(item(repo: nil), demo: false) ?? "nil", "nil")
    expect("27-9 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘A" }.count, 1)
}
