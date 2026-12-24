// App tests: the window with all sessions (app/SessionsHub.swift). Called from tests/app/main.swift.

import Foundation

@MainActor func suite_sessions_hub() {
    var d = HubDraft(text: " --help me \n", folder: "/tmp", place: .worktree, account: "default", model: "opus", effort: "high", mode: "plan")
    expect("hub arguments", d.arguments.joined(separator: "|"), "--bg|--permission-mode|plan|--model|opus|--effort|high|--worktree|--|--help me")
    d.model = ""; d.effort = "wild"; d.mode = "bypassPermissions"; d.place = .local
    expect("hub unknown values", d.arguments.joined(separator: "|"), "--bg|--permission-mode|manual|--|--help me")

    let json = #"[{"sessionId":"a","name":"Old","cwd":"/x/shop","kind":"interactive","status":"idle","startedAt":1},{"sessionId":"b","id":"b1","name":"Job","cwd":"/x/api","kind":"background","status":"busy","state":"working","startedAt":2},{"sessionId":"c","id":"c1","cwd":"/x/web","kind":"background","status":"waiting","state":"blocked","startedAt":3},{"name":"no id"}]"#
    let l = HubText.sorted(HubText.local(Data(json.utf8), account: "work") ?? [])
    expect("hub order", l.map(\.id).joined(), "cba")
    expect("hub name falls back to the folder", l[0].name, "web")
    expect("hub only background sessions have a job", l.map { $0.job ?? "-" }.joined(separator: " "), "c1 b1 -")
    expect("hub search by project", HubText.sorted(l, search: "SHOP").map(\.id).joined(), "a")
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
}
