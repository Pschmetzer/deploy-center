// App tests: the checklist rows of the deploy confirmation (DeployChecklist.swift). Called from tests/app/main.swift.
import Foundation

@MainActor func suite_deploy_checklist_sheet() {
    let a = ChecklistReport(project: "shop", points: [.init(scope: "*", text: "tell support"), .init(scope: "shop", text: "run the migration")])
    let b = ChecklistReport(project: "api", points: [.init(scope: "*", text: "tell support")])
    let rows = DeployChecklistRows.rows([a, b])
    expect("checklist sheet: the point for every project is shown once", rows.map(\.text), ["tell support", "run the migration"])
    expect("checklist sheet: its own project is named, every-project is not", rows.map { $0.project ?? "-" }, ["-", "shop"])
    expect("checklist sheet: nothing without points", DeployChecklistRows.rows([ChecklistReport(project: "x", points: [])]).isEmpty, true)

    // The app's own reminders of earlier versions: listed until they are in checklists.json, moved once.
    let old = ["*": ["tell support", "watch the logs"], "vercel/1": ["run the migration", "check the cache"], "vercel/2": ["x"]]
    let names = ["vercel/1": "shop"]
    let all = DeployChecklistRows.rows([a], old: old, names: names)
    expect("checklist sheet: one list, nothing twice", all.map(\.text), ["tell support", "watch the logs", "run the migration", "check the cache"])
    expect("checklist sheet: what is not in the file yet says where it is kept", all.map { $0.appKey ?? "-" }, ["-", "*", "-", "vercel/1"])
    let moves = DeployChecklistRows.moves(old, names: names, reports: ["shop": a])
    expect("checklist sheet: what moves into the file", moves.map { "\($0.project) \($0.text) \($0.there)" },
           ["* tell support true", "* watch the logs false", "shop run the migration true", "shop check the cache false"])
    expect("checklist sheet: nothing moves before the lists were read", DeployChecklistRows.moves(old, names: names, reports: [:]).isEmpty, true)
}
