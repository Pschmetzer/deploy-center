// Sitemap (SitemapCheck.swift, `deploys sitemap-check`) and its row in the Site checks card (SiteChecks.swift).
import Foundation

func suite_sitemap_check() {
    let json = #"{"sites":[{"project":"vercel:blog","url":"https://blog.example.com","reached":true,"named":true,"sitemap":"https://blog.example.com/missing.xml","status":200,"xml":false,"count":0,"lastmod":null,"probes":[],"foreign":[],"lastmodDays":null,"state":"broken","problems":["the sitemap named in robots.txt does not load as XML (200): https://blog.example.com/missing.xml"],"notes":[]},{"project":"vercel:docs","url":"https://docs.example.com","reached":true,"named":false,"sitemap":"https://docs.example.com/sitemap.xml","status":200,"xml":true,"count":1,"lastmod":"2025-01-01","probes":[{"url":"https://docs.example.com/","status":200}],"foreign":[],"lastmodDays":711,"state":"ok","problems":[],"notes":["newest lastmod is 711 days old"]}],"problems":1,"without":0}"#
    let r = SitemapCheckReport.parse(Data(json.utf8))
    expect("sitemap: read", "\(r?.sites.count ?? 0) \(r?.problems ?? 0) \(r?.sites[1].lastmodDays ?? 0)", "2 1 711")
    expect("sitemap: a broken answer is nil", SitemapCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("sitemap: the headline", r!.summary, L("1 sitemap problem.", "1 Sitemap-Problem."))
    let none = SitemapCheckReport(sites: [r!.sites[1]], problems: 0, without: 1)
    expect("sitemap: without only", none.summary, L("In order where there is one; 1 site has none.", "In Ordnung, wo es eine gibt; 1 Seite hat keine."))
    let site = SiteCheckResult.sitemap(r)
    expect("site checks: only sites with problems are rows", site.rows.map(\.title), ["vercel:blog"])
    expect("site checks: a failed sitemap read names the command", SiteCheckResult.sitemap(nil).summary.contains("deploys sitemap-check"), true)
}
