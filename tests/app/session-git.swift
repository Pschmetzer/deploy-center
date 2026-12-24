// App tests: what a session's folder and transcript say (app/SessionGit.swift): branch, worktree, changes.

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
    expect("session git: a rebase is no change", SessionGit.changedText(SessionFacts(branch: "HEAD", startBranch: "main"), demo: false) == nil, true)
    expect("session git: unchanged", SessionGit.changedText(SessionFacts(branch: "main", startBranch: "main"), demo: false) == nil, true)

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

    // A comment on a diff line names its line in the file, and quoted keys are masked.
    let places = DiffComment.places(["diff --git a/x b/x", "--- a/x", "+++ b/x", "@@ -3,2 +3,3 @@ func f()", " a", "-b", "+c", "+d"])
    expect("diff: headers have no line", places[1] == nil && places[2] == nil && places[3] == nil, true)
    expect("diff: lines of the new file, removed ones of the old", (4...7).map { "\(places[$0]?.line ?? 0)\(places[$0]?.removed == true ? "-" : "")" }, ["3", "4-", "4", "5"])
    let key = "ghp_" + String(repeating: "a", count: 36)
    let message = DiffComment.message([DiffComment(path: "x", place: DiffPlace(line: 4, removed: false), quote: "token = \"\(key)\"", text: "why?")])
    expect("diff: file, line and comment in the message", message.contains("x:4") && message.hasSuffix("\nwhy?"), true)
    expect("diff: a key in the quote is masked", message.contains(key), false)
}
