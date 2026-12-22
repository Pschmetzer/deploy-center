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
    let own = NewCloudSession.script(repo: "acme/shop", account: nil, promptFile: "/tmp/p", copies: "/tmp/c")
    expect("new session own login env", own.contains("\nunset CLAUDE_CONFIG_DIR\n"), true)
    let saved = NewCloudSession.script(repo: "acme/shop", account: NewCloudSession.folder("work", config: config), promptFile: "/tmp/p", copies: "/tmp/c")
    expect("new session saved account", saved.contains("export CLAUDE_CONFIG_DIR='/tmp/it'\\''s/claude-profiles/work'\n"), true)
    expect("new session starts in the copy", saved.contains("cd '/tmp/c/acme/shop' || exit 1\nclaude --cloud \"$(cat '/tmp/p')\""), true)
    expect("new session account, unused first", NewCloudSession.suggested(["a", "b"], lastUsed: ["a": 5]) ?? "nil", "b")
    expect("new session account, oldest", NewCloudSession.suggested(["a", "b"], lastUsed: ["a": 5, "b": 9]) ?? "nil", "a")
}
