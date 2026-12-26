// Sharing a Daily Task (TaskShare.swift, `deploys tasks export` / `import`): reading the clipboard, the repo, the arguments.
import Foundation

func suite_task_share() {
    let share = #"{"kind":"deploy-center-tasks","version":1,"blocks":[{"id":"bugs","name":"Bugs","text":"Fix one bug."}],"task":{"name":"Nightly","blocks":["bugs"],"schedule":{"kind":"daily","at":"02:00","days":[1,2,3,4,5,6,7]},"model":"sonnet"}}"#
    let p = TaskShare.parse(share)
    expect("task share: read", "\(p?.blocks ?? 0) \(p?.taskName ?? "-") \(p?.needsRepo ?? false)", "1 Nightly true")
    let withRepo = share.replacingOccurrences(of: #""model":"sonnet"}"#, with: #""model":"sonnet","repo":"acme/shop"}"#)
    expect("task share: a repo in the file", TaskShare.parse(withRepo)?.needsRepo ?? true, false)
    let blocks = #"{"kind":"deploy-center-tasks","version":1,"blocks":[]}"#
    expect("task share: blocks only need no repo", "\(TaskShare.parse(blocks)?.needsRepo ?? true) \(TaskShare.parse(blocks)?.taskName == nil)", "false true")
    expect("task share: another JSON is nil", TaskShare.parse(#"{"blocks":[],"tasks":[]}"#) == nil, true)
    expect("task share: text is nil", TaskShare.parse("hello") == nil, true)
    let full = TaskShare.parse(#"{"kind":"deploy-center-tasks","blocks":[{"id":"a","name":"Tidy","text":"line 1\nline 2"},{"id":"b","text":["x"]}]}"#)
    expect("task share: the full text is shown", full?.contents.first?.text ?? "-", "line 1\nline 2")
    expect("task share: an odd entry is shown too", [full?.contents.last?.name ?? "-", String(full?.contents.last?.text.contains("x") == true)], ["b", "true"])
    expect("task share: owner/repo", TaskShare.validRepo("acme/shop"), true)
    expect("task share: not owner/repo", TaskShare.validRepo("acme"), false)
    expect("task share: args with a repo", TaskShare.importArgs(p!, repo: " acme/shop "), ["tasks", "import", "-", "--repo", "acme/shop"])
    expect("task share: args without", TaskShare.importArgs(p!, repo: ""), ["tasks", "import", "-"])
    expect("task share: the summary names the task", TaskShare.summary(p!).contains("Nightly"), true)
}
