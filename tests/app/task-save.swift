// App tests: "Save" in the two editors of Settings > Tasks. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_task_save() {
    func result(_ write: @escaping @MainActor () async -> TasksSettings.Written) -> TasksSettings.Written? {
        var out: TasksSettings.Written?
        Task { @MainActor in out = await write() }
        let end = Date().addingTimeInterval(3)
        while out == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return out
    }
    let status = Data(#"{"blocks":[],"tasks":[],"scheduled":false,"accounts":[],"needsSetup":[]}"#.utf8)
    let block = TaskBlock(id: "", name: "Checks", text: "Run the checks.")
    let task = ScheduledTask(id: "", name: nil, repo: "me/app", blocks: ["checks"],
                             schedule: TaskSchedule(kind: "daily", at: "02:00", date: nil, minute: nil, days: [1]),
                             model: "sonnet", on: false, account: nil, last: nil)

    Tool.testRunner = { args in
        if args == ["tasks", "status", "--json"] { return status }
        throw ToolError(message: "looks like a secret")
    }
    TaskBlockEditor.drafts[""] = block
    let refusedBlock = result { await TasksSettings.writeBlock(block) }
    expect("save block, refused: says why", refusedBlock?.error ?? "nil", "looks like a secret")
    expect("save block, refused: the text is kept", TaskBlockEditor.drafts[""]?.text ?? "nil", "Run the checks.")
    expect("save task, refused: says why", result { await TasksSettings.writeTask(task, afterFail: false) }?.error ?? "nil", "looks like a secret")

    Tool.testRunner = { _ in throw ToolError(message: "tasks file unreadable") }
    expect("save block, read error: says why", result { await TasksSettings.writeBlock(block) }?.error ?? "nil", "tasks file unreadable")
    expect("save block, read error: the text is kept", TaskBlockEditor.drafts[""]?.text ?? "nil", "Run the checks.")

    Tool.testRunner = { args in args == ["tasks", "status", "--json"] ? status : Data() }
    let savedBlock = result { await TasksSettings.writeBlock(block) }
    expect("save block, saved: no error", savedBlock.map { $0.error ?? "none" } ?? "no answer", "none")
    expect("save block, saved: the draft goes", TaskBlockEditor.drafts[""] == nil, true)
    expect("save task, saved: no error", result { await TasksSettings.writeTask(task, afterFail: false) }.map { $0.error ?? "none" } ?? "no answer", "none")
    Tool.testRunner = nil
}
