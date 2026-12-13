// GitHub Actions minutes (CIMinutes.swift, `deploys ci-minutes`): reading the report, the headline, the top workflow.
import Foundation

func suite_ci_minutes() {
    let json = #"{"days":30,"pricePerMinute":null,"repos":[{"repo":"acme/api","projects":["render:api"],"runs":101,"failed":1,"minutes":260,"workflows":[{"name":"Test","runs":101,"failed":1,"minutes":260,"average":2.6,"usd":null}],"usd":null}],"minutes":260,"runs":101,"usd":null,"unreadable":[]}"#
    let r = CIMinutesReport.parse(Data(json.utf8))
    expect("ci minutes: read", "\(r?.minutes ?? 0) \(r?.repos.first?.repo ?? "-")", "260 acme/api")
    expect("ci minutes: a broken answer is nil", CIMinutesReport.parse(Data("[]".utf8)) == nil, true)
    expect("ci minutes: headline", r!.headline, L("260 min in 101 runs, last 30 days", "260 Min. in 101 Läufen, letzte 30 Tage"))
    expect("ci minutes: the top workflow", CIMinutesReport.top(r!.repos[0]) ?? "", L("Test: 260 min", "Test: 260 Min."))
}
