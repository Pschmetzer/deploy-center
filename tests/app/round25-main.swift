// App tests: round 25 (app), the main window (docs/IDEEN-25-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round25_main() {
    func linked(_ l: String?) -> Item { Item(id: "1", name: "shop", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: l) }
    // 9: ⌥⌘C copies the site address; not in demo mode, not without one.
    expect("25-9 address", ListKeys.siteAddress(linked("https://shop.example.com"), demo: false) ?? "nil", "https://shop.example.com")
    expect("25-9 demo", ListKeys.siteAddress(linked("https://shop.example.com"), demo: true) ?? "nil", "nil")
    expect("25-9 none", ListKeys.siteAddress(linked(nil), demo: false) ?? "nil", "nil")
    expect("25-9 toast", ListKeys.addressToast(name: "shop"), L("Address of shop copied", "Adresse von shop kopiert"))
    expect("25-9 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘C" }.count, 1)

    // 10: ⌥⌘E opens its own window only where the menu offers it (a linked repo).
    expect("25-10 with repo", ListKeys.windowKey(item()) ?? "nil", Store.key(item()))
    expect("25-10 without repo", ListKeys.windowKey(item(repo: nil)) ?? "nil", "nil")
    expect("25-10 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘E" }.count, 1)
}
