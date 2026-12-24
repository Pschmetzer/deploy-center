// App tests: the rows of the project table (ProjectTable.swift). Called from tests/app/main.swift.
import Foundation

@MainActor func suite_project_table() {
    var i = Item(id: "shop", name: "shop", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    let empty = ProjectTableRow.make(i, key: "k", minutes: nil, cost: nil)
    expect("project table: nothing known shows a dash, and sorts below zero",
           [ProjectTableRow.number(empty.commits), ProjectTableRow.number(empty.prs), ProjectTableRow.number(empty.minutes)], ["–", "–", "–"])
    i.pendingCommits = 0; i.pendingPRs = 2
    let row = ProjectTableRow.make(i, key: "k", minutes: 3, cost: 1.5)
    expect("project table: known figures as numbers", [row.commits, row.prs, row.minutes], [0, 2, 3])
}
