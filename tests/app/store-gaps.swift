// App tests: the next toast, `tell`, a reload over a deploy that just went live, a list with a quarter
// broken, and the status pages (answered here, no network). Called from tests/app/main.swift.

import Foundation

/// The status pages of the test: what each host answers, and how often they were asked.
private final class Pages: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [String: String] = [:]
    private var count = 0
    var down = false
    var asked: Int { lock.lock(); defer { lock.unlock() }; return count }
    subscript(host: String) -> String? {
        get { lock.lock(); defer { lock.unlock() }; return answers[host] }
        set { lock.lock(); answers[host] = newValue; lock.unlock() }
    }
    func fetch(_ request: URLRequest) throws -> (Data, URLResponse) {
        lock.lock(); defer { lock.unlock() }
        count += 1
        guard !down, let url = request.url else { throw URLError(.notConnectedToInternet) }
        let components = url.path.hasSuffix("components.json")
        let body = components ? #"{"components":[{"name":"Email notifications","status":"major_outage"}]}"#
            : answers[url.host ?? ""] ?? #"{"status":{"indicator":"none"}}"#
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { throw URLError(.badServerResponse) }
        return (Data(body.utf8), response)
    }
}

@MainActor func suite_store_gaps() {
    func spin(until done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    nextToast(spin: spin)
    toldOnce()
    doneSurvivesAReload()
    quarterBroken()
    statusPages(spin: spin)
}

@MainActor private func nextToast(spin: (() -> Bool) -> Void) {
    let st = Store(), before = st.messages
    defer { st.messages = before }
    st.show(Store.Toast(text: "undo", ok: true, undoLabel: "Undo", undo: {}))
    st.show(Store.Toast(text: "waiting", ok: true))
    st.toast = nil
    spin { st.toast != nil }
    expect("toast: the waiting one moves up when the undo goes", st.toast?.text ?? "nil", "waiting")
}

@MainActor private func toldOnce() {
    let st = Store(), before = st.messages
    defer { st.messages = before }
    st.tell("Autofix", "token ghp_abcdefghijklmnop1234 refused", ok: false, key: "vercel/shop")
    expect("tell: one line in the messages, not two", st.messages.count, min(before.count + 1, Timing.messageLimit))
    expect("tell: toast and line say the same, the token masked",
           st.toast?.text == st.messages.first?.text && !(st.toast?.text.contains("ghp_abc") ?? true), true)
    expect("tell: kept for the row", st.autofixResult["vercel/shop"]?.text ?? "nil", st.messages.first?.text ?? "-")
}

@MainActor private func doneSurvivesAReload() {
    let st = Store(), start = Date(timeIntervalSince1970: 1_800_000_000)
    var live = item(changed: false, last: "new", head: "new")
    live.state = .done(nil); live.startedAt = start; live.lastAt = start.addingTimeInterval(60)
    st.items[.vercel] = [live]
    // The host's list is behind: it still shows the deploy from before this run.
    var stale = item(changed: true, last: "old", head: "new", commits: 3)
    stale.lastAt = start.addingTimeInterval(-3600)
    st.merge(.vercel, [stale])
    let row = st.items[.vercel]?.first
    var done = false
    if case .done = row?.state { done = true }
    expect("merge: a live row stays live", done, true)
    expect("merge: no commits come back from a stale list", "\(row?.lastSha ?? "-") \(row?.changed ?? true) \(row?.pendingCommits ?? 0)", "new false 0")
}

@MainActor private func quarterBroken() {
    let json = Data(#"[{"name":"a","auto":false,"deployable":true},{"name":"b","auto":false,"deployable":true},{"auto":1},{"name":"c","auto":false,"deployable":true}]"#.utf8)
    let kept = (try? decodeLossy(VercelProject.self, from: json, label: "quarter json", maxBadShare: 0.3)) ?? []
    expect("lossy: a quarter broken keeps the rest", kept.map(\.name), ["a", "b", "c"])
    expect("lossy: and counts the dropped one", DecodeStats.take("quarter json"), 1)
}

@MainActor private func statusPages(spin: (() -> Bool) -> Void) {
    let pages = Pages(), st = Store(), now = Date()
    pages["www.vercel-status.com"] = #"{"status":{"indicator":"major","description":"Elevated errors"}}"#
    pages["status.render.com"] = #"{"status":{"indicator":"minor","description":"Email delayed"}}"#
    st.statusFetch = { try pages.fetch($0) }
    func check(_ at: Date) {
        var done = false
        Task { await st.checkProviders(now: at); done = true }
        spin { done }
    }
    check(now)
    expect("status: the outage is named, trouble with e-mail only is not", st.providerIssues, ["Vercel: Elevated errors"])
    let asked = pages.asked
    check(now.addingTimeInterval(60))
    expect("status: not asked again within two minutes", pages.asked, asked)
    pages.down = true
    check(now.addingTimeInterval(180))
    expect("status: an unreadable page keeps what it said", st.providerIssues, ["Vercel: Elevated errors"])
    check(now.addingTimeInterval(2400))
    expect("status: for half an hour, not longer", st.providerIssues, [])
}
