// App tests: round 17 (app), idea 11: the list by keyboard. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round17_keys() {
    let a = item(.vercel), b = item(.render)
    expect("17-11 highlight finds its row", ListKeys.item(Store.key(b), in: [a, b])?.platform.rawValue ?? "nil", "Render")
    expect("17-11 a filtered-away row is no target", ListKeys.item(Store.key(b), in: [a]) == nil, true)
    expect("17-11 no highlight, no target", ListKeys.item(nil, in: [a, b]) == nil, true)
    var running = a; running.state = .running("building")
    expect("17-11 space does not tick a running row", ListKeys.canTick(running), false)
    expect("17-11 space ticks an idle row", ListKeys.canTick(a), true)
    let notHere = Item(id: "x", name: "x", detail: "", platform: .vercel, deployable: false, auto: false, note: nil, link: nil)
    expect("17-11 space does not tick a row that cannot deploy", ListKeys.canTick(notHere), false)
    expect("17-11 return opens a row with a repo", ListKeys.canOpen(a), true)
    var noRepo = a; noRepo.repo = nil
    expect("17-11 return does nothing without details", ListKeys.canOpen(noRepo), false)
    let main = ShortcutCatalog.groups.first?.entries.map(\.keys) ?? []
    expect("17-11 the keys are in the shortcut list", main.contains("↑ / ↓") && main.contains("↩"), true)
}
