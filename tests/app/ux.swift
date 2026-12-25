// App tests: UX polish (menu bar summary, Claude hint). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_ux() {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let exported = MessagesExport.text([Store.Message(date: t0.addingTimeInterval(60), text: "b\nfailed", ok: false), Store.Message(date: t0, text: "a", ok: true)],
                                       timeZone: TimeZone(identifier: "UTC")!)
    expect("messages export: oldest first, one line each", exported.split(separator: "\n").count, 2)
    expect("messages export: status words", exported.contains("OK") && exported.contains("FAILED  b failed"), true)
    let cleared = Store.Message(date: t0, text: "old", ok: true), since = Store.Message(date: t0.addingTimeInterval(9), text: "new", ok: true)
    expect("messages undo: newer lines stay", MessagesExport.restored([cleared], into: [since]).map(\.text), ["new", "old"])
    expect("messages undo: nothing twice", MessagesExport.restored([cleared], into: [cleared]).count, 1)
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    expect("messages: one group per day", MessagesExport.days([since, cleared, Store.Message(date: t0.addingTimeInterval(-86_400), text: "y", ok: true)], calendar: utc).map(\.lines.count), [2, 1])
    expect("menu bar: both",MenuBarSummary.text(waiting: 5, failed: 2) ?? "", L("5 projects waiting, 2 failed", "5 Projekte warten, 2 fehlgeschlagen"))
    expect("menu bar: only failed", MenuBarSummary.text(waiting: 0, failed: 1) ?? "", L("1 failed", "1 fehlgeschlagen"))
    expect("menu bar: nothing", MenuBarSummary.text(waiting: 0, failed: 0) == nil, true)
    expect("menu bar: running builds come first", MenuBarSummary.text(waiting: 2, failed: 0, building: 1) ?? "", L("1 building, 2 projects waiting", "1 baut, 2 Projekte warten"))
    var runI = Item(id: "r", name: "r", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil); runI.state = .running("x")
    var queI = runI; queI = Item(id: "q", name: "q", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil); queI.state = .queued
    expect("menu bar: a queued deploy is not building", MenuBarSummary.building([runI, queI], hidden: { _ in false }), 1)
    var outside = Item(id: "o", name: "o", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil); outside.building = true
    expect("menu bar: a build started elsewhere is building", MenuBarSummary.building([outside], hidden: { _ in false }), 1)
    expect("running chip and is:running: a build started elsewhere", [QuickFilter.running.count(in: [outside, queI]), [outside, queI].filter(\.isRunning).count], [2, 2])
    expect("menu bar: only builds", MenuBarSummary.text(waiting: 0, failed: 0, building: 3) ?? "", L("3 building", "3 bauen"))
    var bad = Item(id: "f", name: "f", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    bad.lastAt = Date(); bad.lastState = "ERROR"
    var ok = bad; ok = Item(id: "o", name: "o", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    expect("menu bar: failed rows", MenuBarSummary.failed([bad, ok], hidden: { _ in false }).map(\.id), ["f"])
    // A first deploy that failed (no production deploy yet) counts; a project never deployed does not.
    var first = Item(id: "n", name: "n", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    first.latestState = "ERROR"
    expect("menu bar: a failed first deploy counts", MenuBarSummary.failed([first, ok], hidden: { _ in false }).map(\.id), ["n"])
    expect("row: a failed first deploy is not \"never deployed\"", Row.keyFigure(first), Row.KeyFigure.failed)
    expect("menu bar: ⌘1 for the first waiting project", MenuBarSummary.digit(0).map(String.init) ?? "", "1")
    expect("menu bar: ⌘9 for the ninth", MenuBarSummary.digit(8).map(String.init) ?? "", "9")
    expect("menu bar: none after the ninth", MenuBarSummary.digit(9) == nil && MenuBarSummary.digit(-1) == nil, true)
    expect("menu bar: never deployed is not failed", MenuBarSummary.isFailed(ok), false)
    expect("menu bar: a hidden one is left out", MenuBarSummary.failed([bad], hidden: { _ in true }).isEmpty, true)
    expect("claude hint: shown when wanted", ClaudeNudge.visible(wanted: true, dismissed: false), true)
    expect("claude hint: never after the X", ClaudeNudge.visible(wanted: true, dismissed: true), false)
    expect("claude hint: not when nothing to connect", ClaudeNudge.visible(wanted: false, dismissed: false), false)
    expect("claude hint: says what connecting gives", ClaudeNudge.message.contains(L("build logs", "Build-Logs")), true)
}
