// App tests: the checklist rows of the deploy confirmation (DeployChecklist.swift). Called from tests/app/main.swift.
import Foundation

@MainActor func suite_deploy_checklist_sheet() {
    let a = ChecklistReport(project: "shop", points: [.init(scope: "*", text: "tell support"), .init(scope: "shop", text: "run the migration")])
    let b = ChecklistReport(project: "api", points: [.init(scope: "*", text: "tell support")])
    let rows = DeployChecklistRows.rows([a, b])
    expect("checklist sheet: the point for every project is shown once", rows.map(\.text), ["tell support", "run the migration"])
    expect("checklist sheet: its own project is named, every-project is not", rows.map { $0.project ?? "-" }, ["-", "shop"])
    expect("checklist sheet: nothing without points", DeployChecklistRows.rows([ChecklistReport(project: "x", points: [])]).isEmpty, true)
}
