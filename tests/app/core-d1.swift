// Tests for the disk / relief / sessions / scheduled-task fixes of DC-core-d1.

import Foundation

@MainActor func suite_core_d1() {
    // Relief: a tree with a listening port is never paused.
    let l = ReliefPlanner.listeningPids("p100\nf5\np200\nf7\n")
    expect("d1 listeningPids", l, [100, 200])
    expect("d1 hasListener yes", ReliefPlanner.hasListener([5, 200], listening: l), true)
    expect("d1 hasListener no", ReliefPlanner.hasListener([5, 6], listening: l), false)
    expect("d1 listeningPids empty", ReliefPlanner.listeningPids("").isEmpty, true)

    // Session labels/pins: gone only after two answers and 24 h.
    var m = MissingTracker()
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    expect("d1 missing 1st", m.update(known: ["a"], live: [], now: t0), [])
    expect("d1 missing 2nd, too young", m.update(known: ["a"], live: [], now: t0.addingTimeInterval(60)), [])
    expect("d1 back again resets", m.update(known: ["a"], live: ["a"], now: t0.addingTimeInterval(120)), [])
    expect("d1 missing after reset", m.update(known: ["a"], live: [], now: t0.addingTimeInterval(200_000)), [])
    expect("d1 missing 24 h", m.update(known: ["a"], live: [], now: t0.addingTimeInterval(200_000 + 90_000)), ["a"])

    // sendAll summary
    expect("d1 sendAll ok", SessionControlText.sendAllSummary(total: 2, failed: []).contains("2"), true)
    let f = SessionControlText.sendAllSummary(total: 4, failed: [(folder: "shop", reason: "timeout")])
    expect("d1 sendAll partial", f.contains("3") && f.contains("4") && f.contains("shop (timeout)"), true)
    suite_core_d1_clean()
}

@MainActor func suite_core_d1_clean() {
    let a = CleanReport.Item(kind: "worktree", kb: 5, repo: "/x/shop", path: "/x/shop-wt/a b", what: "feat")
    let b = CleanReport.Item(kind: "build", kb: 5, repo: "/x/shop", path: "/x/shop-wt/a b", what: "node_modules")
    expect("d1 clean worktrees only", CleanBackup.worktrees([a, b, a]).count, 1)
    expect("d1 clean env files", CleanBackup.envFiles(in: [".env", ".env.local", ".envrc", "env.txt", ".env.example", "src"]), [".env", ".env.example", ".env.local"])
    expect("d1 clean folder name", CleanBackup.folderName(a), "shop-a_b")
}
