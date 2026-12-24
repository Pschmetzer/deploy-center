// Head tags (MetaCheck.swift, `deploys meta-check`) and its row in the Site checks card (SiteChecks.swift).
import Foundation

func suite_meta_check() {
    let json = #"{"sites":[{"project":"vercel:shop","url":"https://example.com","reached":true,"meta":{"title":"Shop","lang":"de","description":null,"viewport":"width=device-width","canonical":"https://shop.vercel.app/","ogTitle":null,"ogImage":null},"imageStatus":null,"problems":["canonical link to another host: https://shop.vercel.app/"],"notes":["no description"]},{"project":"render:api","url":"https://api.example.net","reached":false,"meta":{},"imageStatus":null,"problems":[],"notes":[]}],"problems":1,"notes":1}"#
    let r = MetaCheckReport.parse(Data(json.utf8))
    expect("meta: read", "\(r?.sites.count ?? 0) \(r?.problems ?? 0) \(r?.sites[0].meta?.title ?? "")", "2 1 Shop")
    expect("meta: an empty meta object reads", r?.sites[1].meta?.title == nil, true)
    expect("meta: a broken answer is nil", MetaCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("meta: the headline", r!.summary, L("1 head tag to fix.", "1 Head-Tag zu reparieren."))
    expect("meta: canonical in words", MetaCheckReport.problem("canonical link to another host: https://shop.vercel.app/"),
           L("canonical points to https://shop.vercel.app/", "Canonical zeigt auf https://shop.vercel.app/"))
    expect("meta: an unknown problem stays", MetaCheckReport.problem("odd"), "odd")
    let site = SiteCheckResult.meta(r)
    expect("site checks: an unreached site is a row too", site.rows.map(\.title), ["vercel:shop", "render:api"])
    expect("site checks: the headline says a page was not checked", site.summary,
           L("1 head tag to fix. 1 page not checked.", "1 Head-Tag zu reparieren. 1 Seite nicht geprüft."))
    let down = MetaCheckReport.parse(Data(#"{"sites":[{"project":"render:api","url":"https://api.example.net","reached":false,"meta":{},"problems":[],"notes":[]}],"problems":0,"notes":0}"#.utf8))
    expect("site checks: not all in order when nothing was read", SiteCheckResult.meta(down).summary, L("1 page not checked.", "1 Seite nicht geprüft."))
    expect("site checks: a failed meta read names the command", SiteCheckResult.meta(nil).summary.contains("deploys meta-check"), true)
}
