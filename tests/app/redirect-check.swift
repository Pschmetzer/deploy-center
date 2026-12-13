// Redirects (RedirectCheck.swift, `deploys redirect-check`) and the Site checks card's rows (SiteChecks.swift).
import Foundation

func suite_redirect_check() {
    let json = #"{"domains":[{"platform":"render","name":"api","host":"plain.example.net","twin":"www.plain.example.net","canonical":"https://plain.example.net","twinAnswers":false,"problems":["no https redirect"],"state":"problem"},{"platform":"vercel","name":"shop","host":"example.com","twin":"www.example.com","canonical":"https://www.example.com","twinAnswers":true,"problems":[],"state":"ok"}],"problems":1}"#
    let r = RedirectCheckReport.parse(Data(json.utf8))
    expect("redirects: read", "\(r?.domains.count ?? 0) \(r?.problems ?? 0)", "2 1")
    expect("redirects: a broken answer is nil", RedirectCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("redirects: no https", RedirectCheckReport.problem("no https redirect"), L("http:// does not go to https://", "http:// führt nicht zu https://"))
    expect("redirects: split", RedirectCheckReport.problem("split: https://a and https://b"), L("two addresses: https://a and https://b", "zwei Adressen: https://a and https://b"))
    expect("redirects: the headline", r!.summary, L("1 domain redirects badly.", "1 Domain leitet schlecht weiter."))
    let site = SiteCheckResult.redirects(r)
    expect("site checks: only problems are rows", site.rows.map(\.title), ["plain.example.net"])
    expect("site checks: a failed read", SiteCheckResult.dns(nil).failed, true)
    expect("site checks: the failed text names the command", SiteCheckResult.seo(nil).summary.contains("deploys seo-check"), true)
}
