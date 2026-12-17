import Foundation

@MainActor func suite_ideen33_tasks() {
    let sched = TaskSchedule(kind: "daily", at: "02:07", date: nil, minute: nil, days: [1])
    func task(_ id: String, _ repo: String, _ blocks: [String], account: String? = nil) -> ScheduledTask {
        ScheduledTask(id: id, name: nil, repo: repo, blocks: blocks, schedule: sched, model: "sonnet", on: true, account: account, last: nil)
    }
    let here = [TaskBlock(id: "lint", name: "Lint", text: "Fix lint.")]
    let add = TaskRules.merge(blocks: here, tasks: [task("a", "o/a", ["lint"])],
        imported: ([TaskBlock(id: "lint", name: "Lint", text: "Other text."), TaskBlock(id: "old", name: "Lint", text: "Fix lint.")],
                   [task("a", "o/b", ["lint"], account: "unknown"), task("z", "o/a", ["old"])]), accounts: [])
    expect("i33 import: a changed block gets a new id", add.blocks.map(\.id), ["lint-2"])
    expect("i33 import: equal task left out, clash renamed", add.tasks.map(\.id), ["a-2"])
    expect("i33 import: tasks follow the new block id", add.tasks.first?.blocks ?? [], ["lint-2"])
    expect("i33 import: switched off, unknown account dropped", add.tasks.first?.on == false && add.tasks.first?.account == nil, true)
    expect("i33 minutes: the saved one is offered", TaskRules.minutes(with: 7).prefix(3).map { $0 }, [0, 5, 7])
    expect("i33 past date", TaskRules.isPast(date: "2000-01-01", at: "09:00"), true)
    expect("i33 future date", TaskRules.isPast(date: "2999-01-01", at: "09:00"), false)
}
