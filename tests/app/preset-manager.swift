// App tests: preset-manager. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_preset_manager() {
    func task(_ id: String, _ repo: String, _ blocks: [String], at: String = "01:00", on: Bool? = true) -> ScheduledTask {
        ScheduledTask(id: id, name: nil, repo: repo, blocks: blocks,
                      schedule: TaskSchedule(kind: "daily", at: at, date: nil, minute: nil, days: Array(1...7)),
                      model: "sonnet", on: on, account: nil, last: nil)
    }
    let base = [task("shop", "acme/shop", ["ideas"]), task("blog", "acme/blog", ["ideas", "bugs"], at: "01:30")]

    expect("ticked: on and has the block", PresetRules.isOn("ideas", repo: "acme/shop", in: base), true)
    expect("not ticked: block missing", PresetRules.isOn("bugs", repo: "acme/shop", in: base), false)
    expect("repo match ignores case", PresetRules.isOn("ideas", repo: "ACME/Shop", in: base), true)
    expect("switched off task is never ticked", PresetRules.isOn("ideas", repo: "acme/shop", in: [task("shop", "acme/shop", ["ideas"], on: false)]), false)

    let added = PresetRules.toggle("bugs", repo: "acme/shop", in: base)
    expect("toggle on adds the block", added[0].blocks, ["ideas", "bugs"])
    let removed = PresetRules.toggle("bugs", repo: "acme/blog", in: base)
    expect("toggle off removes the block", removed[1].blocks, ["ideas"])
    let last = PresetRules.toggle("ideas", repo: "acme/shop", in: base)
    expect("last block stays, task switched off", "\(last[0].blocks) \(last[0].on ?? true)", "[\"ideas\"] false")
    let back = PresetRules.toggle("bugs", repo: "acme/shop", in: last)
    expect("ticking a switched-off task starts fresh with that block", "\(back[0].blocks) \(back[0].on ?? false)", "[\"bugs\"] true")
    let fresh = PresetRules.toggle("bugs", repo: "acme/new", in: base)
    expect("new repo gets a task at a free time", "\(fresh.count) \(fresh[2].id) \(fresh[2].schedule.at ?? "") \(fresh[2].on ?? false)", "3 new 02:00 true")

    expect("shift wraps at midnight", PresetRules.shifted("23:45", by: 30) ?? "nil", "00:15")
    expect("bad time is nil", PresetRules.shifted("25:00", by: 0) == nil, true)

    let p = TaskPreset(id: "p", name: "All", blocks: ["ideas", "bugs"], model: "haiku", at: "03:00")
    let applied = PresetRules.apply(p, to: ["acme/blog", "acme/new"], in: base)
    expect("apply replaces blocks, keeps id", "\(applied[1].id) \(applied[1].blocks) \(applied[1].model ?? "") \(applied[1].schedule.at ?? "")", "blog [\"ideas\", \"bugs\"] haiku 03:00")
    expect("apply staggers new repos", "\(applied.count) \(applied[2].schedule.at ?? "")", "3 03:30")
    expect("apply leaves other repos alone", applied[0].blocks, ["ideas"])

    let blocks = [TaskBlock(id: "ideas", name: "Ideas", text: "x"), TaskBlock(id: "bugs", name: "Bugs", text: "y")]
    expect("defaults: one per block plus all", PresetRules.defaults(blocks).count, 3)
    expect("clean drops gone blocks and empty presets",
           PresetRules.clean([p, TaskPreset(id: "q", name: "Gone", blocks: ["old"], model: "sonnet", at: "01:00")], blocks: [blocks[0]]).map(\.blocks), [["ideas"]])
    expect("rows: tasks first, then known, no twins", PresetRules.rows(tasks: base, known: ["acme/zoo", "ACME/shop", "acme/app"], query: ""),
           ["acme/shop", "acme/blog", "acme/app", "acme/zoo"])
    expect("rows filter", PresetRules.rows(tasks: base, known: [], query: "blo"), ["acme/blog"])

    let tb = [TaskBlock(id: "ideas", name: "Ideas", text: "Find ideas."), TaskBlock(id: "bugs", name: "Bugs", text: "Fix bugs.")]
    expect("prompt text: blocks in order, as the CLI sends them", PresetRules.promptText(["bugs", "ideas", "gone"], blocks: tb),
           "## Bugs\nFix bugs.\n\n## Ideas\nFind ideas.\n")
    let pre = [TaskPreset(id: "a", name: "A", blocks: ["bugs", "ideas"], model: "sonnet", at: "01:00")]
    expect("matching preset ignores block order", PresetRules.matching(pre, task: base[1])?.id ?? "nil", "a")
    expect("no match for other blocks", PresetRules.matching(pre, task: base[0]) == nil, true)
    expect("no match for a switched-off task", PresetRules.matching(pre, task: task("b", "acme/blog", ["ideas", "bugs"], on: false)) == nil, true)
    expect("domain from the main list, case ignored", PresetRules.domain(for: "Acme/Shop", in: [("acme/shop", nil), ("acme/shop", "shop.example")]) ?? "nil", "shop.example")
    expect("no domain for an unknown repo", PresetRules.domain(for: "acme/x", in: [("acme/shop", "shop.example")]) == nil, true)

    var wk = TaskPreset(id: "w", name: "Week", blocks: ["ideas"], model: "haiku", at: "08:00", days: [5, 1, 3, 1, 9], step: 15)
    expect("days: sorted, unique, valid only", PresetRules.days(of: wk), [1, 3, 5])
    expect("days: none means every day", PresetRules.days(of: TaskPreset(id: "x", name: "", blocks: [], model: "sonnet", at: "01:00")), Array(1...7))
    expect("own step", PresetRules.step(of: wk), 15)
    expect("plan uses the own step", PresetRules.plan(wk, repos: ["a/a", "b/b", "c/c"]).map(\.at), ["08:00", "08:15", "08:30"])
    let appliedWeek = PresetRules.apply(wk, to: ["acme/shop"], in: base)
    expect("apply writes the weekdays", appliedWeek[0].schedule.days ?? [], [1, 3, 5])
    wk.days = [1, 2, 3, 4, 5]
    expect("days text Mon-Fri", PresetRules.daysText(wk), L("Mon–Fri", "Mo–Fr"))
    let fol = TaskPreset(id: "f", name: "F", blocks: ["bugs", "ideas"], model: "sonnet", at: "01:00")
    expect("following: same blocks and model", PresetRules.following(fol, tasks: base), ["acme/blog"])
    expect("set off", PresetRules.setOn(false, repos: ["ACME/shop"], in: base).map { $0.on ?? true }, [false, true])
    expect("set model", PresetRules.setModel("opus", repos: ["acme/blog"], in: base).map { $0.model ?? "" }, ["sonnet", "opus"])
    let rowsAll = ["acme/shop", "acme/blog", "acme/new"]
    expect("filter with task", PresetRules.filter(rowsAll, by: .withTask, tasks: base, presets: [fol]), ["acme/shop", "acme/blog"])
    expect("filter without task", PresetRules.filter(rowsAll, by: .withoutTask, tasks: base, presets: [fol]), ["acme/new"])
    expect("filter no preset", PresetRules.filter(rowsAll, by: .noPreset, tasks: base, presets: [fol]), ["acme/shop"])
    let file = try! JSONEncoder().encode([fol, TaskPreset(id: "g", name: "Gone", blocks: ["old"], model: "sonnet", at: "01:00")])
    let imported = PresetRules.importing(file, into: [fol], blocks: tb, newId: { "new" })
    expect("import: taken id renamed, unknown blocks dropped", imported?.map(\.id) ?? [], ["f", "new"])
    expect("import: no presets in the file", PresetRules.importing(Data("{}".utf8), into: [], blocks: tb) == nil, true)
    // Export carries the blocks; import adds the missing ones and reads old files.
    let local = [TaskBlock(id: "bugs", name: "Bugs", text: "fix bugs")]
    let mine = TaskPreset(id: "m", name: "Mine", blocks: ["bugs", "custom"], model: "sonnet", at: "01:00")
    let ex = PresetRules.exportFile([mine], blocks: local + [TaskBlock(id: "custom", name: "Custom", text: "do x")])
    expect("export: used blocks with text", ex.blocks.map(\.id), ["bugs", "custom"])
    let readBack = PresetRules.readFile(try! JSONEncoder().encode(ex))
    expect("file: new form round-trips", readBack == ex, true)
    expect("file: old list still read", PresetRules.readFile(try! JSONEncoder().encode([mine]))?.blocks.isEmpty ?? false, true)
    expect("file: junk is none", PresetRules.readFile(Data("{}".utf8)) == nil, true)
    let pl = PresetRules.plan(ex, into: [], blocks: local, newId: { "n" })
    expect("plan: the missing block is new", pl.newBlocks.map(\.name), ["Custom"])
    expect("plan: the preset keeps both blocks", pl.presets.first?.blocks ?? [], ["bugs", "custom"])
    let other = [TaskBlock(id: "z", name: "Bugs", text: "fix bugs")]
    expect("plan: same name and text under another id is reused", PresetRules.plan(ex, into: [], blocks: other).presets.first?.blocks.first ?? "", "z")
    let old = PresetRules.PresetFile(presets: [mine])
    expect("plan: old file drops blocks that are not here", PresetRules.plan(old, into: [], blocks: local).presets.first?.blocks ?? [], ["bugs"])
    let secretBlock = TaskBlock(id: "k", name: "Key", text: "token ghp_" + String(repeating: "a", count: 36))
    expect("export: a block that looks like a secret stays out", PresetRules.exportFile([TaskPreset(id: "s", name: "S", blocks: ["k"], model: "sonnet", at: "01:00")], blocks: [secretBlock]).blocks.isEmpty, true)
}
