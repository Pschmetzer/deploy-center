// App tests: round 21 (app), the main window (docs/IDEEN-21-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round21_main() {
    // 9: the search filter in one place, and the counts of saved searches.
    var f = failedItem(); f.lastAt = Date(timeIntervalSince1970: 1_000)
    let r = item(.render, changed: true)
    let rows = [f, r]
    expect("21-9 failed only", SearchFilter.count(rows, query: "is:failed", note: { _ in nil }), rows.filter(\.failed).count)
    expect("21-9 platform", SearchFilter.count(rows, query: "host:render", note: { _ in nil }), 1)
    expect("21-9 waiting", SearchFilter.count(rows, query: "is:waiting", note: { _ in nil }), rows.filter(\.waitsOnYou).count)
    // One waiting rule (Item.waitsOnYou) for the chip, the filter, the summary bar and the subtitle: a running row does not wait.
    var busy = item(.vercel, changed: true); busy.state = .running("building")
    var locked = Item(id: "x", name: "x", detail: "", platform: .vercel, deployable: false, auto: false, note: nil, link: nil); locked.changed = true
    expect("one rule: running and undeployable rows do not wait",
           "\(QuickFilter.waiting.count(in: [busy, locked, r])) \(SearchFilter.count([busy, locked, r], query: "is:waiting", note: { _ in nil }))", "1 1")
    var skipped = r; skipped.state = .skipped("Ignored Build Step")
    var previewed = r; previewed.state = .done(nil); previewed.previewId = "dpl_1"
    var shipped = r; shipped.state = .done(nil)
    expect("a skipped build or a preview leaves the commits waiting, a finished deploy does not",
           [skipped, previewed, shipped].map(\.waitsOnYou), [true, true, false])
    expect("one rule: same words", waitingProjectsText(1), L("1 project waiting", "1 Projekt wartet"))
    expect("21-9 the note is searched", SearchFilter.count(rows, query: "nightly", note: { Store.key($0) == Store.key(r) ? "nightly job" : nil }), 1)
    expect("21-9 nothing matches", SearchFilter.count(rows, query: "zzz-none", note: { _ in nil }), 0)
    expect("21-9 empty search shows all", SearchFilter.count(rows, query: "", note: { _ in nil }), 2)
    expect("21-9 title", SearchFilter.title("is:failed host:render", count: 3), "is:failed host:render (3)")
}

@MainActor func suite_round21_untick() {
    // 10: ⇧⌘A is listed once, in the main window.
    let main = ShortcutCatalog.groups.first?.entries ?? []
    expect("21-10 listed in the main window", main.contains { $0.keys == "⇧⌘A" }, true)
    expect("21-10 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⇧⌘A" }.count, 1)
}
