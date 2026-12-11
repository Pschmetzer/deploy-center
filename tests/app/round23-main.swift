// App tests: round 23 (app), the main window (docs/IDEEN-23-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round23_main() {
    // 9: ⌥⌘O opens only a web page the row links to.
    func linked(_ l: String?) -> Item { Item(id: "1", name: "shop", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: l) }
    expect("23-9 no link", ListKeys.siteURL(linked(nil))?.absoluteString ?? "nil", "nil")
    expect("23-9 https", ListKeys.siteURL(linked("https://shop.example.com"))?.absoluteString ?? "nil", "https://shop.example.com")
    expect("23-9 not a web page", ListKeys.siteURL(linked("file:///etc/hosts"))?.absoluteString ?? "nil", "nil")
    expect("23-9 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘O" }.count, 1)

    // 10: ⌥⌘S copies the summary; the toast names the row.
    expect("23-10 toast", ListKeys.summaryToast(name: "shop"), L("Summary of shop copied", "Zusammenfassung von shop kopiert"))
    expect("23-10 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘S" }.count, 1)
}
