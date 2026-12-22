// App tests: what a session's folder and transcript say (app/SessionGit.swift): branch, worktree, context, changes.

import Foundation

@MainActor func suite_session_git() {
    let main = SessionGit.parseHead("/tmp/shop\n/tmp/shop/.git\n/tmp/shop/.git\nmain\n")
    expect("session git: branch", main?.branch, "main")
    expect("session git: no worktree", main?.worktree == nil, true)
    let linked = SessionGit.parseHead("/tmp/shop-fix\n/tmp/shop/.git/worktrees/shop-fix\n/tmp/shop/.git\nfix\n")
    expect("session git: worktree", linked?.worktree, "shop-fix")
    expect("session git: no repository", SessionGit.parseHead("") == nil, true)

    let head = Data(#"""
    {"type":"queue-operation"}
    {"type":"user","isSidechain":false,"gitBranch":"main"}
    {"type":"user","isSidechain":false,"gitBranch":"fix"}
    """#.utf8)
    expect("session git: start branch", SessionGit.startBranch(head: head), "main")
    expect("session git: changed", SessionGit.changedText(SessionFacts(branch: "fix", startBranch: "main"), demo: false)?.contains("main"), true)
    expect("session git: unchanged", SessionGit.changedText(SessionFacts(branch: "main", startBranch: "main"), demo: false) == nil, true)

    let answer = #"{"type":"assistant","isSidechain":false,"message":{"usage":{"input_tokens":2,"cache_creation_input_tokens":1000,"cache_read_input_tokens":50000,"output_tokens":9}}}"#
    let side = #"{"type":"assistant","isSidechain":true,"message":{"usage":{"input_tokens":7}}}"#
    let compact = #"{"type":"system","subtype":"compact_boundary"}"#
    expect("session git: context of the main conversation", SessionGit.contextTokens(tail: Data((answer + "\n" + side).utf8)), 51002)
    expect("session git: none after a compaction", SessionGit.contextTokens(tail: Data((answer + "\n" + compact).utf8)) == nil, true)
    expect("session git: cut first line", SessionGit.contextTokens(tail: Data((#"okens":5}}}"# + "\n" + answer).utf8)), 51002)

    let c = SessionGit.parseChanges(numstat: Data("3\t1\ta b.txt\u{0}-\t-\tlogo.png\u{0}".utf8), untracked: Data("new.txt\u{0}nested/\u{0}".utf8))
    expect("session git: files", c.files.map(\.path), ["a b.txt", "logo.png", "new.txt"])
    expect("session git: added", c.files.first?.added, 3)
    expect("session git: binary", c.files[1].added == nil, true)
    let many = SessionGit.parseChanges(numstat: Data(), untracked: Data((0..<(SessionGit.maxFiles + 2)).map { "f\($0)\u{0}" }.joined().utf8))
    expect("session git: files cut", many.more, 2)

    expect("session git: short diff", SessionGit.clip(Data("+a\n-b\n".utf8)), SessionDiff(lines: ["+a", "-b"], cut: false))
    let long = SessionGit.clip(Data(String(repeating: "+x\n", count: SessionGit.maxLines + 1).utf8))
    expect("session git: lines cut", long.cut && long.lines.count == SessionGit.maxLines, true)
    expect("session git: long line cut", SessionGit.clip(Data(String(repeating: "y", count: 600).utf8)).cut, true)
}
