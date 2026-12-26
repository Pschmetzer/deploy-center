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

    let merged = CloudCleanerRow(id: "1", title: "t", lines: ["t", "Cloud · Merged"], flags: [])
    expect("cloud row: merged on the page is finished", merged.finished(cli: nil), true)
    expect("cloud row: not when its pull requests could not be checked", merged.finished(cli: "unchecked"), false)
    expect("cleaner: all checked, nothing to say", CloudCleanerText.prProblem(failed: false, unchecked: 0) == nil, true)
    expect("cleaner: a failed lookup is said", CloudCleanerText.prProblem(failed: true, unchecked: 0) != nil, true)
    expect("cleaner: one unchecked session, singular", CloudCleanerText.prProblem(failed: false, unchecked: 1)?.contains(L("1 session stays", "1 Sitzung bleibt")) ?? false, true)
    expect("bridge: nothing done for lack of a check is not ok", ClaudeBridge.cleanupAnswer([], problem: "gh")["ok"] as? Bool ?? true, false)
    expect("bridge: done in part is ok, with a warning", ClaudeBridge.cleanupAnswer([["session": "s"]], problem: "gh")["warning"] as? String ?? "", "gh")
    expect("bridge: nothing to do is ok", ClaudeBridge.cleanupAnswer([], problem: nil)["ok"] as? Bool ?? false, true)
    expect("new session account, unused first", NewCloudSession.suggested(["a", "b"], lastUsed: ["a": 5]) ?? "nil", "b")
    expect("new session account, oldest", NewCloudSession.suggested(["a", "b"], lastUsed: ["a": 5, "b": 9]) ?? "nil", "a")

    // A start that failed in Terminal: the list can be had back, without replacing what was typed since.
    expect("restore: offered with an empty draft", NewCloudSession.canRestore(draft: "", last: "- fix the footer"), true)
    expect("restore: not over typed tasks", NewCloudSession.canRestore(draft: "a new one", last: "- fix the footer"), false)
    expect("restore: nothing to restore", NewCloudSession.canRestore(draft: "", last: "  \n"), false)
}
