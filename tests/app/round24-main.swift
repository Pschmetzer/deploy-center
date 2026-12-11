// App tests: round 24 (app), the main window (docs/IDEEN-24-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round24_main() {
    // 9: ⌥⌘G opens the repo on its host; not in demo mode, not without a repo.
    expect("24-9 repo", ListKeys.repoURL(item(), demo: false)?.absoluteString ?? "nil", "https://github.com/me/app")
    expect("24-9 demo", ListKeys.repoURL(item(), demo: true)?.absoluteString ?? "nil", "nil")
    expect("24-9 no repo", ListKeys.repoURL(item(repo: nil), demo: false)?.absoluteString ?? "nil", "nil")
    expect("24-9 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘G" }.count, 1)
}
