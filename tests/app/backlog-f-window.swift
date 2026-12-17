// App tests: backlog F, main window: quoted searches, the search total, footer texts. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_backlog_f_window() {
    let quoted = "\"api is:failed web\" is:running shop"
    expect("f: a quoted phrase survives removing an operator",
           ActiveFilters.removing("is:running", from: quoted), "\"api is:failed web\" shop")
    expect("f: an operator inside quotes is not removed",
           ActiveFilters.removing("is:failed", from: quoted), "\"api is:failed web\" is:running shop")
    expect("f: removing the words drops the whole phrase", ActiveFilters.removing("text", from: quoted), "is:running")

    let plain = item(changed: true, commits: 2)
    var live = Item(id: "live", name: "live", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    live.changed = false
    let rows = [plain, live]
    expect("f: all rows without filters", ContentView.listed(rows, onlyChanged: false, hidden: { _ in false }).count, 2)
    expect("f: changed only", ContentView.listed(rows, onlyChanged: true, hidden: { _ in false }).map(\.id), ["app"])
    expect("f: hidden rows are not counted", ContentView.listed(rows, onlyChanged: false, hidden: { $0.id == "live" }).count, 1)

    expect("f: more, nothing unread", ContentView.moreTitle(unread: 0), L("More", "Mehr"))
    expect("f: more names the errors", ContentView.moreTitle(unread: 3), L("More · 3 errors", "Mehr · 3 Fehler"))
    let base = L("Preview deploy of the selection (not live)", "Vorschau-Deploy der Auswahl (nicht live)")
    expect("f: preview, ready", ContentView.previewTitle(count: 1, canPreview: true), base)
    expect("f: preview, nothing ticked", ContentView.previewTitle(count: 0, canPreview: false),
           base + L(" – nothing ticked", " – nichts angehakt"))
    expect("f: no errors, empty list", ContentView.errorList(rows), "")
}
