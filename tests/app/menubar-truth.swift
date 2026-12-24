// App tests: the menu bar and the spoken answers never read "unknown" or "muted" as "all good", and a
// notification's action waits for its row. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_menubar_truth() {
    let st = Store()
    st.doctor = try? JSONDecoder().decode(Doctor.self, from: Data(#"{"jq":true,"githubCli":true,"vercelCli":true,"vercelApi":true,"vercelLoggedIn":true,"renderKey":false}"#.utf8))
    var a = item(changed: true, commits: 2); a.pendingPRs = 2
    var b = item(changed: true, commits: 1); b.id = "b"; b.name = "b"; b.repo = "acme/b"; b.pendingPRs = 5
    st.items[.vercel] = [a, b]
    st.loadedAt[.vercel] = Date()
    st.menuMuted = [Store.key(b)]
    expect("menu: muted PRs are not in the menu's count", st.menuWaiting.prs, 2)
    expect("menu: muted projects are not in the menu's count", st.menuWaiting.projects, 1)
    expect("menu: they still wait for deploy all", st.waiting.projects, 2)
    expect("menu: muted waiting ones are said", MenuBarSummary.muted(1)?.contains("1") ?? false, true)
    expect("menu: none muted, nothing said", MenuBarSummary.muted(0) == nil, true)

    expect("failed: read lists leave no doubt", st.failureDoubt() ?? "-", "-")
    expect("failed: none, said when read", IntentText.failed([], doubt: nil), L("No deploy failed.", "Kein Deploy ist fehlgeschlagen."))
    st.lastLoadError[.vercel] = Store.LoadFailure(message: "boom", at: Date())
    let doubt = st.failureDoubt() ?? ""
    expect("failed: an unread list is named", doubt, L("Vercel not read", "Vercel nicht gelesen"))
    expect("failed: an unread list is not 'none failed'", IntentText.failed([], doubt: doubt).contains(doubt), true)
    expect("failed: the named ones keep the doubt", IntentText.failed([failedItem()], doubt: doubt).hasSuffix(doubt + "."), true)
    var s = StateSummary(); s.unread = doubt
    expect("state: unread is not 'no red builds'", s.spoken.contains(L("No red builds.", "Keine roten Builds.")), false)
    expect("state: the line does not count zero", s.line.hasSuffix(L("red builds ?", "rote Builds ?")), true)
    s.failedBuilds = 2
    expect("state: known failures still counted", s.spoken.contains(L("2 red builds.", "2 rote Builds.")), true)

    var got: [String] = []
    st.withRow(Store.key(a)) { got.append($0.id) }
    expect("notification: a row that is there is used at once", got, [a.id])
    var late = item(changed: false); late.id = "late"; late.name = "late"
    st.withRow(Store.key(late), timeout: 5) { got.append($0.id) }
    expect("notification: an unread row waits", got.count, 1)
    st.items[.vercel] = [a, b, late]
    let end = Date().addingTimeInterval(5)
    while got.count < 2 && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    expect("notification: and runs once it is read", got, [a.id, "late"])
}
