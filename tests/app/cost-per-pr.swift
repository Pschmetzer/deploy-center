// Cost per pull request (CostPerPR.swift, `deploys cost-per-pr`): reading the report, amounts, the headline.
import Foundation

func suite_cost_per_pr() {
    let json = #"{"days":30,"project":null,"priced":true,"pullRequests":3,"minutes":17,"usd":0.27,"perPullRequest":{"minutes":5.67,"usd":0.09},"withoutPullRequest":{"builds":1,"minutes":2},"list":[{"repo":"acme/api","number":7,"title":"Faster","builds":1,"failedBuilds":0,"projects":["api"],"minutes":10,"usd":0.2}]}"#
    let r = CostPerPRReport.parse(Data(json.utf8))
    expect("cost per pr: read", "\(r?.pullRequests ?? 0) \(r?.list.first?.number ?? 0)", "3 7")
    expect("cost per pr: a broken answer is nil", CostPerPRReport.parse(Data("[]".utf8)) == nil, true)
    expect("cost per pr: minutes alone", CostPerPRReport.amount(minutes: 10, usd: nil), "10 min")
    expect("cost per pr: no figure", CostPerPRReport.amount(minutes: nil, usd: nil), "–")
    expect("cost per pr: the headline names the count", r?.headline.hasPrefix(L("3 pull requests, last 30 days: ", "3 Pull Requests, letzte 30 Tage: ")) ?? false, true)
    let pr = { (repo: String) in CostPerPRReport.PR(repo: repo, number: 12, title: "t", builds: 1, failedBuilds: 0, minutes: 1, usd: nil) }
    expect("cost per pr: the same number in two repos is two rows", pr("acme/api").rowID == pr("acme/web").rowID, false)
    expect("cost per pr: the row names the repo", pr("acme/api").repoName(demo: false), "api")
    expect("cost question: rose only above +5 %", [CostExtras.costsRose(40), CostExtras.costsRose(3), CostExtras.costsRose(-40), CostExtras.costsRose(nil)], [true, false, false, false])
    let cheap = CostExtras.whyPrompt([(name: "api", build: 1, builds: 2)], rose: false)
    expect("cost question: no rise is not claimed", cheap.contains(L("went up", "gestiegen")), false)
    expect("cost question: a rise is said", CostExtras.whyPrompt([], rose: true).contains(L("went up", "gestiegen")), true)
}
