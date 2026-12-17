// Pull request size (PRSize.swift, `deploys pr-size`).
import Foundation

func suite_pr_size() {
    let json = #"{"days":30,"pullRequests":5,"unknown":1,"sizes":[{"size":"S","range":"under 50 lines","pullRequests":2,"builds":4,"failedBuilds":1,"failedPct":25},{"size":"L","range":"400 to 999","pullRequests":0,"builds":0,"failedBuilds":0,"failedPct":null},{"size":"XL","range":"1000 or more","pullRequests":1,"builds":3,"failedBuilds":2,"failedPct":67}],"repos":[],"biggest":[],"verdict":{"small":"S","big":"XL","smallPct":25,"bigPct":67}}"#
    let r = PRSizeReport.parse(Data(json.utf8))
    expect("pr-size: read", "\(r?.pullRequests ?? 0) \(r?.sizes.count ?? 0) \(r?.unknown ?? 0)", "5 3 1")
    expect("pr-size: a broken answer is nil", PRSizeReport.parse(Data("[]".utf8)) == nil, true)
    expect("pr-size: a size", PRSizeReport.line(r!.sizes[2]), "XL · 1 PR · " + L("67% of 3 builds failed", "67 % von 3 Builds fehlgeschlagen"))
    expect("pr-size: an empty size", PRSizeReport.line(r!.sizes[1]), "L · 0 PRs")
    expect("pr-size: the finding", r!.finding ?? "nil", L("XL pull requests failed 67% of their builds, S ones 25%.", "XL-Pull-Requests: 67 % ihrer Builds fehlgeschlagen, S: 25 %."))
    expect("pr-size: no verdict, no finding", PRSizeReport(days: 30, pullRequests: 1, unknown: 0, sizes: [], verdict: nil).finding == nil, true)
}
