// App tests: the "New cloud session" form (app/NewCloudSession.swift). Called from tests/app/main.swift.

import Foundation

@MainActor func suite_new_cloud_session() {
    let t = NewCloudSession.tasks("- Fix the header\n\n  2. Add a test \n3 columns\n")
    expect("new session tasks", t.joined(separator: "|"), "Fix the header|Add a test|3 columns")
    expect("new session one task", NewCloudSession.prompt(["Fix it"]), "Fix it")
    expect("new session bundle", NewCloudSession.prompt(t).hasSuffix("1. Fix the header\n2. Add a test\n3. 3 columns"), true)
    expect("new session url", NewCloudSession.url(repo: "acme/shop", prompt: "a&b c")?.absoluteString ?? "nil",
           "https://claude.ai/code?prompt=a%26b%20c&repositories=acme%2Fshop")
    expect("new session bad repo", NewCloudSession.url(repo: "acme", prompt: "x") == nil, true)
    expect("new session no text", NewCloudSession.url(repo: "acme/shop", prompt: "") == nil, true)
    expect("new session account, unused first", NewCloudSession.suggested(["a", "b"], lastUsed: ["a": 5]) ?? "nil", "b")
    expect("new session account, oldest", NewCloudSession.suggested(["a", "b"], lastUsed: ["a": 5, "b": 9]) ?? "nil", "a")
}
