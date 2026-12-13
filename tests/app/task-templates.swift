// Ready-made prompt blocks (TaskTemplates.swift): adding a template as a block of your own.
import Foundation

func suite_task_templates() {
    let deps = TaskBlock(id: "deps", name: "Update dependencies", text: "Bring the dependencies up to date.")
    let mine = [TaskBlock(id: "ideas", name: "Ideas", text: "x")]
    expect("templates: added under its own id", TaskTemplates.adding(deps, to: mine)?.map(\.id) ?? [], ["ideas", "deps"])
    expect("templates: there already, nothing to add", TaskTemplates.adding(deps, to: mine + [deps]) == nil, true)
    expect("templates: has", TaskTemplates.has(deps, in: mine + [deps]), true)
    let taken = mine + [TaskBlock(id: "deps", name: "My deps", text: "mine"), TaskBlock(id: "deps-2", name: "More", text: "m")]
    expect("templates: a taken id gets the next free number", TaskTemplates.adding(deps, to: taken)?.last?.id ?? "", "deps-3")
    expect("templates: the own block keeps its text", TaskTemplates.adding(deps, to: taken)?.first { $0.id == "deps" }?.text ?? "", "mine")

    // ready-made presets
    let flaky = TaskBlock(id: "flaky", name: "Fix flaky tests", text: "Find tests that flip.")
    let json = #"[{"id":"quality","title":"Quality","name":"Quality (daily)","blocks":["deps","flaky"],"model":"haiku","every":"daily","at":"02:00","days":[1,2,3,4,5,6,7],"templates":[{"id":"deps","name":"Update dependencies","text":"Bring the dependencies up to date."},{"id":"flaky","name":"Fix flaky tests","text":"Find tests that flip."}]}]"#
    let ready = (try? JSONDecoder().decode([TaskTemplates.Ready].self, from: Data(json.utf8))) ?? []
    expect("presets: decoded", ready.map(\.title), ["Quality"])
    if let r = ready.first {
        let mineDeps = TaskBlock(id: "deps", name: "My deps", text: "mine")
        let (b, ids) = TaskTemplates.install(r, into: [mineDeps, flaky])
        expect("presets: the missing template is added under a free id, the present one reused", b.map(\.id), ["deps", "flaky", "deps-2"])
        expect("presets: the ids in the preset's order", ids, ["deps-2", "flaky"])
        let p = TaskTemplates.preset(r, ids: ids, uuid: "u1")
        expect("presets: the window's preset", [p.id, p.name, p.model, p.at], ["ready-quality-u1", "Quality", "haiku", "02:00"])
        expect("presets: its blocks", p.blocks, ["deps-2", "flaky"])
        expect("presets: installing twice adds nothing", TaskTemplates.install(r, into: b).blocks.count, 3)
    }
}
