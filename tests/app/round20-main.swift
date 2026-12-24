// App tests: round 20 (app), the main window (docs/IDEEN-20-app.md). Called from tests/app/main.swift.

import AppKit
import SwiftUI

@MainActor func suite_round20_main() {
    // 9: the list as Markdown.
    var f = failedItem(); f.lastAt = Date(timeIntervalSince1970: 1_000)
    var w = item(.render, changed: true, commits: 2); w.lastAt = Date(timeIntervalSince1970: 1_000)
    let lines = ListMarkdown.text([f, w]).components(separatedBy: "\n")
    // Green text is readable in light mode.
    NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
        guard let c = Color.goodGreen.usingColorSpace(.sRGB) else { return expect("green resolves", false, true) }
        let lin: (CGFloat) -> Double = { v in v <= 0.04045 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
        expect("green on white at least 4.5:1", 1.05 / (l + 0.05) >= 4.5, true)
    }
    var p = item(.render, changed: false, commits: 0); p.paused = true
    expect("a paused row is folded away", ParkedRows.arranged([p, w], show: false, pinned: { _ in false }).count, 1)
    expect("shown, it sits at the bottom", ParkedRows.arranged([p, w], show: true, pinned: { _ in false }).last?.paused, true)
    expect("alone it still shows", ParkedRows.arranged([p], show: false, pinned: { _ in false }).count, 1)
    expect("20-9 two lines", lines.count, 2)
    expect("20-9 failed row", lines[0], "- **app** · Vercel · " + L("failed", "fehlgeschlagen"))
    expect("20-9 waiting row", lines[1], "- **app** · Render · " + L("changes waiting", "Änderungen warten"))
    expect("20-9 empty list", ListMarkdown.text([]), "")
    let owners = ["vercel:web": "a", "web": "b", "w*": "c", "we*": "d"]
    expect("owner by platform and name", ListMarkdown.owner("web", platform: "vercel", in: owners), "a")
    expect("owner by name", ListMarkdown.owner("web", platform: "render", in: owners), "b")
    expect("owner by longest prefix", ListMarkdown.owner("webshop", platform: "render", in: owners), "d")
    expect("no owner", ListMarkdown.owner("api", platform: "render", in: owners), nil as String?)
    let table = ListMarkdown.table([f], checkPath: { _ in "/a|b" }, owners: [:]).components(separatedBy: "\n")
    let came = try? JSONDecoder().decode(RecurringReport.self, from: Data(#"{"known":[{"when":"2026-03-03","fix":null},{"when":"2026-03-04","fix":"→ set NODE_VERSION"}]}"#.utf8))
    expect("earlier fix in words", came?.sentence, L("This error came on 2026-03-04. It helped: set NODE_VERSION", "Dieser Fehler kam am 2026-03-04. Geholfen hat: set NODE_VERSION"))
    expect("nothing known says nothing", RecurringReport(known: []).sentence, nil as String?)
    expect("table has a head, a rule and a row", table.count, 3)
    expect("a pipe in a cell is escaped", table[2].contains("/a\\|b"), true)
}

@MainActor func suite_round20_escape() {
    // 10: Esc clears only when something is set.
    expect("20-10 search set", EscapeClear.applies(search: "is:failed", onlyChanged: false), true)
    expect("20-10 changed only", EscapeClear.applies(search: "", onlyChanged: true), true)
    expect("20-10 nothing set", EscapeClear.applies(search: "  ", onlyChanged: false), false)
    expect("20-10 listed in the shortcut sheet", ShortcutCatalog.groups.flatMap(\.entries).contains { $0.keys == "⎋" }, true)
}
