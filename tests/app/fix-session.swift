// App tests: one fix session for a failure cause shared by several projects (ClaudeQuestions.fixGroup).

import Foundation

@MainActor func suite_fix_session() {
    let g = ErrorPatterns.group([("vercel/b", "lockfile"), ("vercel/a", "lockfile")])
    guard let first = g.first else { expect("fix session: a group exists", false, true); return }
    let p = ClaudeQuestions.fixGroup(first)
    expect("fix session: names the projects", p.contains("a, b"), true)
    expect("fix session: names the cause", p.contains(first.pattern.title), true)
    expect("fix session: opens as a claude link", ClaudeOpen.url(prompt: p)?.scheme ?? "nil", "claude")
}
