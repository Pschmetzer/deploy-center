// Search engines (SEOCheck.swift, `deploys seo-check`): reading the report, the reasons, the headline.
import Foundation

func suite_seo_check() {
    let json = #"{"sites":[{"platform":"render","name":"api","url":"https://api.example.com","status":200,"hidden":["noindex header","robots.txt disallows all"],"notes":[],"state":"hidden"},{"platform":"vercel","name":"shop","url":"https://shop.example.com","status":200,"hidden":[],"notes":[],"state":"ok"}],"hidden":1}"#
    let r = SEOCheckReport.parse(Data(json.utf8))
    expect("seo check: read", "\(r?.sites.count ?? 0) \(r?.hidden ?? 0)", "2 1")
    expect("seo check: a broken answer is nil", SEOCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("seo check: reasons", SEOCheckReport.reason(r!.sites[0]), L("noindex header, robots.txt disallows all", "noindex-Header, robots.txt sperrt alles"))
    expect("seo check: the headline", r!.summary, L("1 production site is hidden from search engines.", "1 Produktionsseite ist vor Suchmaschinen versteckt."))
    let down = SEOCheckReport.parse(Data(#"{"sites":[{"platform":"vercel","name":"shop","url":"https://shop.example.com","status":200,"hidden":[],"notes":[],"state":"ok"},{"platform":"vercel","name":"gone","url":"https://gone.example.com","status":503,"hidden":[],"notes":["HTTP 503"],"state":"down"}],"hidden":0}"#.utf8))!
    expect("seo check: a site not reached is said", down.summary, L("Every checked production site can be indexed. 1 site not checked (no answer or HTTP error).",
                                                                  "Jede geprüfte Produktionsseite kann indexiert werden. 1 Seite nicht geprüft (keine Antwort oder HTTP-Fehler)."))
    expect("seo check: and is a row", SiteCheckResult.seo(down).rows.map { "\($0.title) \($0.detail)" }, ["vercel:gone " + L("not checked: HTTP 503", "nicht geprüft: HTTP 503")])
    let allDown = SEOCheckReport(sites: [down.sites[1]], hidden: 0)
    expect("seo check: nothing reached, no all-clear", allDown.summary, L("1 site not checked (no answer or HTTP error).", "1 Seite nicht geprüft (keine Antwort oder HTTP-Fehler)."))
}
