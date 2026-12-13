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
}
