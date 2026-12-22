// App tests: round 22 (app), the main window (docs/IDEEN-22-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round22_main() {
    // 9: ⇧⌥⌘P pins the highlighted row; the toast names it and says which way.
    expect("22-9 pinned", ListKeys.pinToast(name: "shop", pinned: true), L("shop is pinned to the top", "shop ist oben angeheftet"))
    expect("22-9 unpinned", ListKeys.pinToast(name: "shop", pinned: false), L("shop is no longer pinned", "shop ist nicht mehr angeheftet"))
    expect("22-9 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⇧⌥⌘P" }.count, 1)

    // 10: ⌥⌘N opens the note of the highlighted row, starting from what is there.
    expect("22-10 existing note", ListKeys.noteDraft("check the cache"), "check the cache")
    expect("22-10 no note yet", ListKeys.noteDraft(nil), "")
    expect("22-10 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘N" }.count, 1)
}
