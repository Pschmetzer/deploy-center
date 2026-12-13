// Search engines (SEOCheck.swift, `deploys seo-check`): reading the report, the reasons, the headline.
import Foundation

func suite_seo_check() {
    let json = #"{"sites":[{"platform":"render","name":"api","url":"https://api.example.com","status":200,"hidden":["noindex header","robots.txt disallows all"],"notes":[],"state":"hidden"},{"platform":"vercel","name":"shop","url":"https://shop.example.com","status":200,"hidden":[],"notes":[],"state":"ok"}],"hidden":1}"#
    let r = SEOCheckReport.parse(Data(json.utf8))
    expect("seo check: read", "\(r?.sites.count ?? 0) \(r?.hidden ?? 0)", "2 1")
    expect("seo check: a broken answer is nil", SEOCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("seo check: reasons", SEOCheckReport.reason(r!.sites[0]), L("noindex header, robots.txt disallows all", "noindex-Header, robots.txt sperrt alles"))
    expect("seo check: the headline", r!.summary, L("1 production site is hidden from search engines.", "1 Produktionsseite ist vor Suchmaschinen versteckt."))
}
