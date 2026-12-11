// App tests: round 23 (app), the Claude Code sessions window (docs/IDEEN-23-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift.

import AppKit

@MainActor func suite_round23_templates() {
    // 1: own templates after the fixed ones; trimmed, each once, no secrets, at most ten.
    let fixed = SessionControlText.templates
    let all = SessionControlText.allTemplates(custom: "  Write the changelog line.\n\nWrite the changelog line.\nuse Authorization: Bearer abc.def-123456 for it\n" + fixed[0])
    expect("23-1 fixed first", Array(all.prefix(fixed.count)), fixed)
    expect("23-1 own added once, trimmed, no secret", Array(all.dropFirst(fixed.count)), ["Write the changelog line."])
    expect("23-1 nothing own", SessionControlText.allTemplates(custom: "").count, fixed.count)
    let many = (1...15).map { "Step \($0)" }.joined(separator: "\n")
    expect("23-1 at most ten own", SessionControlText.allTemplates(custom: many).count, fixed.count + 10)
}

@MainActor func suite_round23_drafts() {
    // 2: a cancelled text is kept per session; an empty or sent one removes it.
    let kept = SessionControlText.keepDraft("Also check the cache", for: "a", in: ["b": "other"])
    expect("23-2 kept", kept["a"] ?? "nil", "Also check the cache")
    expect("23-2 others stay", kept["b"] ?? "nil", "other")
    expect("23-2 blank removes", SessionControlText.keepDraft("  \n", for: "a", in: kept)["a"] ?? "nil", "nil")
    expect("23-2 sent removes", SessionControlText.keepDraft("", for: "a", in: kept).count, 1)
}
