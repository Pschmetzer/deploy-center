// Missing pages (NotFoundCheck.swift, `deploys notfound-check`) and its row in the Site checks card (SiteChecks.swift).
import Foundation

func suite_notfound_check() {
    let json = #"{"sites":[{"project":"netlify:app","url":"https://app.example.com","path":"/deploys-notfound-check-1","status":200,"final":"https://app.example.com/deploys-notfound-check-1","redirects":0,"links":false,"state":"soft","problems":["a missing page answers 200: a soft 404"],"notes":[]},{"project":"render:broken","url":"https://broken.example.com","path":"/x","status":502,"final":"https://broken.example.com/x","redirects":0,"links":false,"state":"error","problems":["a missing page answers 502, a server error"],"notes":[]},{"project":"vercel:shop","url":"https://example.com","path":"/x","status":404,"final":"https://example.com/x","redirects":0,"links":true,"state":"ok","problems":[],"notes":[]}],"problems":2}"#
    let r = NotFoundCheckReport.parse(Data(json.utf8))
    expect("notfound: read", "\(r?.sites.count ?? 0) \(r?.problems ?? 0)", "3 2")
    expect("notfound: a broken answer is nil", NotFoundCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("notfound: the headline", r!.summary, L("2 sites do not answer 404 for a missing page.", "2 Seiten antworten auf eine fehlende Seite nicht mit 404."))
    expect("notfound: a soft 404", NotFoundCheckReport.line(r!.sites[0]), L("200, a soft 404", "200, ein Soft-404"))
    expect("notfound: a server error", NotFoundCheckReport.line(r!.sites[1]), L("502, a server error", "502, ein Serverfehler"))
    let site = SiteCheckResult.notFound(r)
    expect("site checks: only sites with problems are rows", site.rows.map(\.title), ["netlify:app", "render:broken"])
    expect("site checks: a failed missing-page read names the command", SiteCheckResult.notFound(nil).summary.contains("deploys notfound-check"), true)
}
