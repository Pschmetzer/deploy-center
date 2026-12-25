// Security alerts (Vulns.swift, `deploys vulns`): reading the report, the counts, the link.
import Foundation

func suite_vulns() {
    let json = #"{"min":"low","repos":[{"repo":"acme/api","projects":["render:api"],"open":3,"counts":{"critical":1,"high":2,"medium":0,"low":0},"worst":"critical","oldestDays":4,"alerts":[]}],"open":3,"unreadable":["acme/closed"],"noRepo":0}"#
    let r = VulnsReport.parse(Data(json.utf8))
    expect("vulns: read", "\(r?.open ?? 0) \(r?.repos.first?.repo ?? "-") \(r?.unreadable.count ?? 0)", "3 acme/api 1")
    expect("vulns: a broken answer is nil", VulnsReport.parse(Data("[]".utf8)) == nil, true)
    expect("vulns: counts", VulnsReport.counts(r!.repos[0].counts), L("1 critical, 2 high", "1 kritisch, 2 hoch"))
    expect("vulns: the link", VulnsReport.url("acme/api")?.absoluteString ?? "", "https://github.com/acme/api/security/dependabot")
    expect("vulns: the headline", r!.summary, L("3 open security alerts in 1 repo.", "3 offene Sicherheitswarnungen in 1 Repo."))
    expect("vulns: an older answer has no exploited count", VulnsReport.line(r!.repos[0]), VulnsReport.counts(r!.repos[0].counts))
    let k = VulnsReport.parse(Data(json.replacingOccurrences(of: #""oldestDays":4"#, with: #""oldestDays":4,"exploited":1"#).utf8))
    expect("vulns: exploited in front", VulnsReport.line(k!.repos[0]), L("1 being exploited", "1 wird ausgenutzt") + " · " + L("1 critical, 2 high", "1 kritisch, 2 hoch"))
}
