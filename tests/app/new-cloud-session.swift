// App tests: the "New cloud session" form (app/NewCloudSession.swift). Called from tests/app/main.swift.

import Foundation

@MainActor func suite_new_cloud_session() {
    let t = NewCloudSession.tasks("- Fix the header\n\n  2. Add a test \n3 columns\n")
    expect("new session tasks", t.joined(separator: "|"), "Fix the header|Add a test|3 columns")
    expect("new session one task", NewCloudSession.prompt(["Fix it"]), "Fix it")
    expect("new session bundle", NewCloudSession.prompt(t).hasSuffix("1. Fix the header\n2. Add a test\n3. 3 columns"), true)
    expect("new session repo", NewCloudSession.validRepo("acme/shop.js") && NewCloudSession.validRepo("acme/.github"), true)
    expect("new session bad repo", ["acme", "../x", "acme/..", "a/b/c", "a/$(x)", "-a/b"].contains(where: NewCloudSession.validRepo), false)
    let config = URL(fileURLWithPath: "/tmp/it's")
    expect("new session own login", NewCloudSession.folder("default", config: config) == nil, true)
    let run = NewCloudSession.script(repo: "acme/shop", accounts: [NewCloudSession.folder("work", config: config), nil], promptFile: "/tmp/p", copies: "/tmp/c")
    expect("new session accounts in order", run.contains("for account in '/tmp/it'\\''s/claude-profiles/work' ''; do\n"), true)
    expect("new session starts in the copy", run.contains("cd '/tmp/c/acme/shop' || exit 1\n"), true)
    let refused = NewCloudSession.refusals("5\t/a\n9\t\nbad\n7\t/a\n")
    expect("new session refusals", "\(refused["/a"] ?? 0) \(refused[""] ?? 0) \(refused.count)", "7.0 9.0 2")
    expect("cloud row runs", CloudCleanerRow(id: "1", title: "", lines: [], flags: ["busy"]).runs, true)
    expect("cloud row waits", CloudCleanerRow(id: "1", title: "", lines: [], flags: ["waiting for input"]).runs, false)
    var signedIn = true, archived: [Int] = []
    for n in CloudCleaner.whileOn([1, 2, 3], { signedIn }) { archived.append(n); signedIn = false }
    expect("sign out stops the loop", archived, [1])
    expect("new session account, unused first", NewCloudSession.suggested(["a", "b"], lastUsed: ["a": 5]) ?? "nil", "b")
    expect("new session account, oldest", NewCloudSession.suggested(["a", "b"], lastUsed: ["a": 5, "b": 9]) ?? "nil", "a")
}
