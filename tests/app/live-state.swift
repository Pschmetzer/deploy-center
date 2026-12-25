// App tests: when "everything is live" may be said (app/LiveState.swift). Called from tests/app/main.swift.

import Foundation

@MainActor func suite_live_state() {
    let json = #"[{"name":"shop","repo":"acme/shop","ref":"main","changed":false,"lastSha":"abc","lastAt":1000,"lastState":"READY","headError":"not logged in to GitHub (gh auth login)"},{"name":"docs","repo":"acme/docs","ref":"main","headSha":"abc","headAt":1,"changed":false},{"name":"raw","noRepo":"no git repo"},{"name":"nogh","repo":"acme/nogh","ref":"main","paused":true}]"#
    let rows = ((try? decodeLossy(VercelProject.self, from: Data(json.utf8), label: "test")) ?? [])
        .map { $0.item(id: $0.name, platform: .vercel, detail: "", note: nil, link: nil, latestState: nil) }
    guard rows.count == 4 else { expect("unknown: rows read", rows.count, 4); return }
    expect("unknown: only a row whose head could not be read", rows.map(\.headUnknown), [true, false, false, false])
    expect("unknown: not shown as up to date", Row.keyFigure(rows[0]), Row.KeyFigure.unknown)
    expect("unknown: not live on the wall", WallTile.of(rows[0]), WallTile.unknown)
    expect("unknown: the next step is named", rows[0].unknownText.contains("gh auth login"), true)
    expect("unknown: the status says it", IntentText.status(rows[0]).contains(rows[0].unknownText), true)
    expect("unknown: a missing branch asks for its name", Item.unknownStep("the repo or branch is not on GitHub, or this login cannot see it").contains("SSO"), true)

    let st = Store()
    st.doctor = try? JSONDecoder().decode(Doctor.self, from: Data(#"{"jq":true,"githubCli":true,"vercelCli":true,"vercelApi":true,"vercelLoggedIn":true,"renderKey":false}"#.utf8))
    st.items[.vercel] = rows
    st.loadedAt[.vercel] = Date()
    let doubt = st.liveDoubt() ?? ""
    expect("unknown: not all live, and which project", doubt.contains("shop"), true)
    expect("unknown: the summary says it", waitingSummary(Store.Waiting(), doubt: doubt), doubt)
    expect("unknown: Siri says it", IntentText.waiting([], doubt: doubt), doubt + ".")
    expect("unknown: the spoken summary says it", Speech.summary(waiting: 0, failed: 0, running: 0, doubt: doubt), doubt + ".")
    expect("unknown: the widgets are told", st.makeSnapshot().unknownOn ?? [], ["Vercel"])
    expect("unknown: a platform's own read error does not send to gh", Item.unknownStep("HTTP 401: the Render key is wrong or expired").contains("gh auth"), false)

    // Every platform in use has to be connected, read and current.
    st.items[.vercel] = [rows[1]]
    expect("live: read now, and a platform never used does not count", st.liveDoubt() ?? "-", "-")
    st.fromCache = [.vercel]
    expect("live: a saved copy names its time", st.liveDoubt()?.contains(uiTimeOrDay(st.loadedAt[.vercel] ?? .distantPast)) ?? false, true)
    st.fromCache = []
    st.lastLoadError[.vercel] = Store.LoadFailure(message: "boom", at: Date())
    expect("live: a failed list is not read", st.liveDoubt() ?? "-", L("Vercel not read", "Vercel nicht gelesen"))
    st.lastLoadError = [:]
    st.loadedAt[.render] = Date()
    expect("live: a used platform that is logged out is not read", st.liveDoubt() ?? "-", L("Render not read", "Render nicht gelesen"))
    expect("live: nothing read at all is not live", Store().liveDoubt() == nil, false)

    st.lastLoadError[.vercel] = Store.LoadFailure(message: "boom", at: Date())
    expect("shortcut: a failed read is not \"nothing waits\"", IntentText.nothingToDeploy(doubt: st.liveDoubt(dated: false)).contains("Vercel"), true)

    // The widgets' snapshot: a list that was not read is unknown, old rows do not count as fresh.
    st.loadedAt[.render] = nil
    st.lastLoadError[.vercel] = Store.LoadFailure(message: "boom", at: Date())
    let read = st.loadedAt[.vercel]
    expect("widgets: old rows are not unread", st.snapshotReads().unread, [])
    expect("widgets: old rows are vouched for from their own time", st.snapshotReads().copyFrom, read)
    st.items[.vercel] = []
    expect("widgets: a failed list without rows is unread", st.makeSnapshot().unread ?? [], ["Vercel"])
    expect("widgets: and counts as unknown", st.makeSnapshot().unknownOn ?? [], ["Vercel"])
    expect("widgets: nothing read at all is unread", Store().makeSnapshot().unread?.isEmpty == false, true)
    let now = Date(), old = now.addingTimeInterval(-3 * 3600)
    expect("widgets: an old list is already out of date", Store.vouched(copyFrom: old, now: now) < now, true)
    expect("widgets: a fresh one is not", Store.vouched(copyFrom: nil, now: now), now.addingTimeInterval(Store.validity))
    expect("widgets: the same old time is not written again", Store.writesAgain(last: old, new: old, now: now), false)
    expect("widgets: a later one is", Store.writesAgain(last: old, new: now, now: now), true)
}
