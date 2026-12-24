// CI health (CIHealth.swift, `deploys ci-health`): reading the report, the first red workflow, the toast.
import Foundation

func suite_ci_health() {
    let json = #"{"days":14,"repos":[{"repo":"acme/shop","projects":[],"default":"main","red":1,"workflows":[{"name":"CI","runs":5,"passed":2,"state":"red","redSince":"2026-11-29T00:00:00Z","flaky":1,"lastUrl":null,"passRate":40,"redHours":24},{"name":"Deploy","runs":1,"passed":1,"state":"green","redSince":null,"flaky":0,"lastUrl":null,"passRate":100,"redHours":null}]}],"red":1,"flaky":1,"unreadable":[]}"#
    let r = CIHealth.parse(Data(json.utf8))
    expect("ci health: read", "\(r?.red ?? 0) \(r?.flaky ?? 0) \(r?.repos.first?.workflows.count ?? 0)", "1 1 2")
    expect("ci health: a broken answer is nil", CIHealth.parse(Data("[]".utf8)) == nil, true)
    expect("ci health: the first red", CIHealth.firstRed(r!) ?? "", "acme/shop: CI")
    let green = CIHealth.Report(days: 14, repos: [.init(repo: "acme/api", red: 0, workflows: [])], red: 0, flaky: 0)
    expect("ci health: all green", CIHealth.line(green), L("CI is green everywhere – copied", "CI ist überall grün – kopiert"))
    expect("ci health: the table comes with the numbers", CIHealth.markdown(Data(#"{"markdown":"CI table","red":0}"#.utf8)) ?? "", "CI table")
    expect("ci health: no table, nothing to copy", CIHealth.markdown(Data(json.utf8)) == nil, true)
}
