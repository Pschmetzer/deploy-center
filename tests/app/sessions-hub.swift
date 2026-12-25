// App tests: the window with all sessions (app/SessionsHub.swift). Called from tests/app/main.swift.

import SwiftUI

@MainActor func suite_sessions_hub() {
    func spin(until done: () -> Bool) {
        let end = Date().addingTimeInterval(3)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    var d = HubDraft(text: " --help me \n", folder: "/tmp", place: .worktree, account: "default", model: "opus", effort: "high", mode: "plan")
    expect("hub arguments", d.arguments.joined(separator: "|"), "--bg|--permission-mode|plan|--model|opus|--effort|high|--worktree|--|--help me")
    d.model = ""; d.effort = "wild"; d.mode = "bypassPermissions"; d.place = .local
    expect("hub unknown values", d.arguments.joined(separator: "|"), "--bg|--permission-mode|manual|--|--help me")

    let json = #"[{"sessionId":"a","name":"Old","cwd":"/x/shop","kind":"interactive","status":"idle","startedAt":1},{"sessionId":"b","id":"b1","name":"Job","cwd":"/x/api","kind":"background","status":"busy","state":"working","startedAt":2},{"sessionId":"c","id":"c1","cwd":"/x/web","kind":"background","status":"waiting","state":"blocked","startedAt":3},{"name":"no id"}]"#
    let l = HubText.sorted(HubText.local(Data(json.utf8), account: "work") ?? [])
    expect("hub order", l.map(\.id).joined(), "cba")
    expect("hub name falls back to the folder", l[0].name, "web")
    expect("hub only background sessions have a job", l.map { $0.job ?? "-" }.joined(separator: " "), "c1 b1 -")
    // l: c is a background job that asks, b one that works, a rests in another program.
    expect("hub silent sessions are locked", l.map { HubText.silent($0, reporting: ["b"]) ? "1" : "0" }.joined(), "101")
    expect("hub not read yet: nothing locked", l.contains { HubText.silent($0, reporting: nil) }, false)
    var rested = l[1]; rested.status = .idle
    expect("hub a resting job is resumed, so it is not locked", HubText.silent(rested, reporting: []), false)
    func s(_ id: String, _ st: HubSession.Status) -> HubSession { HubSession(id: id, name: id, folder: "", status: st, account: "default") }
    expect("hub unread: finished while not on screen; the open one and gone ones are not marked",
           HubText.unread(old: [s("x", .working), s("y", .working)], new: [s("x", .idle), s("y", .idle)], marked: ["gone"], open: "y"), Set(["x"]))
    expect("hub search by project",HubText.sorted(l, search: "SHOP").map(\.id).joined(), "a")
    let wt = HubText.local(Data(#"[{"sessionId":"w","cwd":"/x/shop/.claude/worktrees/calm-owl-1","status":"busy"}]"#.utf8), account: "work") ?? []
    expect("hub: a worktree session belongs to its project", wt.map(\.project), ["shop"])
    expect("hub search finds it by project", HubText.sorted(wt, search: "shop").map(\.id), ["w"])
    let row = #"{"session":"w","cwd":"/x/shop/.claude/worktrees/calm-owl-1","pid":1,"state":"working","lastAt":1,"lastEvent":"Stop","lastTool":null,"bash":null,"alive":true,"calls":[],"idleS":1,"bashS":null,"pending":false,"reason":null,"stuck":false}"#
    let live = (try? JSONDecoder().decode(ControlSession.self, from: Data(row.utf8))).map { [$0] } ?? []
    expect("project hint: a worktree session counts for its repo", SessionLinks.here(live, repo: "acme/shop", name: "web").count, 1)
    expect("hub bad list", HubText.local(Data("error".utf8), account: "work") == nil, true)

    let snap = #"{"cloud":{"sessions":[{"id":"s1","title":"A","url":"https://claude.ai/code/s1","prs":[{"state":"OPEN"}]},{"id":"s2","url":"https://evil.example/s2"},{"id":"s3","url":"https://claude.ai/code/s3","gone":true}]}}"#
    let c = (try? JSONDecoder().decode(HubText.Snapshot.self, from: Data(snap.utf8))).map(HubText.cloud) ?? []
    expect("hub cloud", c.map { "\($0.id) \($0.prs)" }.joined(separator: ","), "s1 1")

    expect("hub repo ssh", HubText.repo(remote: "git@github.com:acme/shop.git\n") ?? "nil", "acme/shop")
    expect("hub repo https", HubText.repo(remote: "https://github.com/acme/shop") ?? "nil", "acme/shop")
    expect("hub repo elsewhere", HubText.repo(remote: "https://gitlab.com/acme/shop") == nil, true)

    expect("hub order, full last", HubText.order(["a", "b", "c"], full: ["a"]).joined(), "bca")
    expect("hub full by count", HubText.full(running: 5, limit: 5, refusedAt: nil, now: 9), true)
    expect("hub free again by count", HubText.full(running: 3, limit: 5, refusedAt: 8, now: 9), false)
    expect("hub full after a refusal", HubText.full(running: nil, limit: nil, refusedAt: 100, now: 200), true)
    expect("hub next account, folder not trusted", HubText.refused("Workspace not trusted. Run `claude` once"), true)
    expect("hub no next account after a timeout", HubText.refused("Error: timed out"), false)
    expect("hub refusal is old", HubText.full(running: nil, limit: nil, refusedAt: 100, now: 3000), false)

    let drafts = HubDrafts()
    drafts.text("a").wrappedValue = "long task"
    expect("hub draft stays with its session", drafts.text("a").wrappedValue + "|" + drafts.text("b").wrappedValue, "long task|")
    drafts.sent("older text", from: "a")
    expect("hub draft typed meanwhile is kept", drafts.text("a").wrappedValue, "long task")
    drafts.sent("long task", from: "a")
    expect("hub sent draft is emptied", drafts.text("a").wrappedValue, "")

    let t = Date(timeIntervalSince1970: 1000)
    expect("hub first read at once", HubText.readAgain(last: nil, working: false, factor: 4, now: t), true)
    expect("hub working: every 10 s", HubText.readAgain(last: t, working: true, factor: 1, now: t.addingTimeInterval(10)), true)
    expect("hub all rest: not after 10 s", HubText.readAgain(last: t, working: false, factor: 1, now: t.addingTimeInterval(10)), false)
    expect("hub all rest: after 30 s", HubText.readAgain(last: t, working: false, factor: 1, now: t.addingTimeInterval(30)), true)
    expect("hub saving power: twice as long", HubText.readAgain(last: t, working: true, factor: 2, now: t.addingTimeInterval(10)), false)

    // The cloud list says how old it is, and a failed read is said instead of swallowed.
    MainActor.assumeIsolated {
        let hub = SessionsHub()
        Tool.testRunner = { _ in throw ToolError(message: "offline") }
        Task { await hub.refreshCloud() }
        spin { hub.cloudError != nil }
        expect("hub cloud error is kept", hub.cloudError ?? "nil", "offline")
        Tool.testRunner = { _ in Data(#"{"cloud":{"checkedAt":500,"sessions":[{"id":"s1","url":"https://claude.ai/code/s1"}]}}"#.utf8) }
        Task { await hub.refreshCloud() }
        spin { hub.cloudError == nil }
        expect("hub cloud read again", "\(hub.cloud.count) \(hub.cloudAt?.timeIntervalSince1970 ?? 0) \(hub.cloudError ?? "nil")", "1 500.0 nil")

        // What happened to one session is said under that session only.
        Tool.testRunner = { _ in throw ToolError(message: "offline") }
        Task { _ = await hub.send("hi", to: HubSession(id: "s2", name: "shop", folder: "/tmp", status: .working, account: "default")) }
        spin { hub.notes["s2"] != nil }
        expect("hub note stays with its session", "\(hub.notes["s2"] ?? "nil")|\(hub.notes["s3"] ?? "nil")|\(hub.notes[""] ?? "nil")", "offline|nil|nil")
        Tool.testRunner = nil
    }

    // A finished session's row: live, merged but waiting, or nothing when git cannot tell or the commit is older.
    final class Said { var text: String? }
    let said = Said()
    Task {
        let older = await SessionLive.judge(head: "aaa", committedAt: 5, startedAt: 10, lastSha: "aaa", headSha: "aaa") { _, _ in true }
        let live = await SessionLive.judge(head: "aaa", committedAt: 20, startedAt: 10, lastSha: "bbb", headSha: "ccc") { _, b in b == "bbb" }
        let waiting = await SessionLive.judge(head: "aaa", committedAt: 20, startedAt: 10, lastSha: "bbb", headSha: "ccc") { _, b in b == "ccc" }
        let unknown = await SessionLive.judge(head: "aaa", committedAt: 20, startedAt: 10, lastSha: "bbb", headSha: "ccc") { _, _ in nil }
        said.text = [older, live, waiting, unknown].map { $0.map { "\($0)" } ?? "-" }.joined(separator: " ")
    }
    spin { said.text != nil }
    expect("session live state", said.text ?? "", "- live waiting -")
}
