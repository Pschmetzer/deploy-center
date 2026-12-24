// Actions audit (ActionsAudit.swift, `deploys actions-audit`).
import Foundation

func suite_actions_audit() {
    let json = #"{"repos":[{"repo":"acme/shop","projects":[],"workflows":[{"file":"greet.yml","problems":["permissions: write-all"],"warnings":["some-org/lint@v2 is not pinned to a commit"]},{"file":"ci.yml","problems":[],"warnings":[]}],"problems":1,"warnings":1},{"repo":"acme/api","projects":[],"workflows":[],"problems":0,"warnings":0}],"problems":1,"warnings":1,"unreadable":[]}"#
    let r = ActionsAuditReport.parse(Data(json.utf8))
    expect("actions audit: read", "\(r?.repos.count ?? 0) \(r?.problems ?? 0) \(r?.warnings ?? 0)", "2 1 1")
    expect("actions audit: a broken answer is nil", ActionsAuditReport.parse(Data("[]".utf8)) == nil, true)
    expect("actions audit: the headline", r!.summary, L("1 problems, 1 warnings in the workflows.", "1 Probleme, 1 Warnungen in den Workflows."))
    expect("actions audit: unpinned in words", ActionsAuditReport.finding("some-org/lint@v2 is not pinned to a commit"), L("some-org/lint@v2 not pinned", "some-org/lint@v2 nicht gepinnt"))
    expect("actions audit: an unknown finding stays", ActionsAuditReport.finding("odd"), "odd")
    expect("actions audit: only files with findings", ActionsAuditReport.line(r!.repos[0]).hasPrefix("greet.yml: "), true)
    expect("actions audit: a clean repo has no line", ActionsAuditReport.line(r!.repos[1]), "")
    let closed = ActionsAuditReport.parse(Data(#"{"repos":[],"problems":0,"warnings":0,"unreadable":["acme/api"]}"#.utf8))
    expect("actions audit: no all-clear for unread repos", closed?.summary, L("Repos checked: 0, not readable: 1.", "Repos geprüft: 0, nicht lesbar: 1."))
    expect("actions audit: the folder", ActionsAuditReport.url("acme/shop")?.absoluteString ?? "nil", "https://github.com/acme/shop/tree/HEAD/.github/workflows")
}
