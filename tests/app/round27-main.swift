// App tests: round 27 (app), the main window (docs/IDEEN-27-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round27_main() {
    // 9: ⌥⌘A copies the repo address; not in demo mode, not without a repo.
    expect("27-9 address", ListKeys.repoAddress(item(), demo: false) ?? "nil", "https://github.com/me/app")
    expect("27-9 demo", ListKeys.repoAddress(item(), demo: true) ?? "nil", "nil")
    expect("27-9 no repo", ListKeys.repoAddress(item(repo: nil), demo: false) ?? "nil", "nil")
    expect("27-9 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘A" }.count, 1)
}

@MainActor func suite_round27_shortcutsearch() {
    // 10: the shortcut list filtered by words in title or keys.
    let all = ShortcutCatalog.groups
    expect("27-10 empty keeps all", ShortcutCatalog.filtered(all, " ").count, all.count)
    let log = ShortcutCatalog.filtered(all, "⌘L")
    expect("27-10 by keys", log.flatMap(\.entries).contains { $0.keys == "⌘L" }, true)
    expect("27-10 only hits", ShortcutCatalog.filtered(all, "highlighted row").flatMap(\.entries).allSatisfy { $0.title.lowercased().contains("highlighted row") || $0.title.lowercased().contains("hervorgehobene") }, true)
    expect("27-10 nothing", ShortcutCatalog.filtered(all, "zzzz").count, 0)
}
