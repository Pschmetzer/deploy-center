// Caching (CacheCheck.swift, `deploys cache-check`) and its row in the Site checks card (SiteChecks.swift).
import Foundation

func suite_cache_check() {
    let json = #"{"sites":[{"project":"vercel:shop","url":"https://example.com","reached":true,"html":{"cacheControl":"public, max-age=3600","maxAge":3600,"problems":["HTML kept 3600s: visitors see the old version after a deploy"],"notes":[]},"assets":[{"url":"https://example.com/assets/app.css","cacheControl":"max-age=31536000, immutable","maxAge":31536000,"hashed":false,"problems":["no hash in the name but kept 31536000s: a deploy may not reach browsers"],"notes":[]}],"problems":2},{"project":"render:blog","url":"https://blog.example.net","reached":true,"html":{"cacheControl":"","maxAge":null,"problems":[],"notes":["no Cache-Control on the HTML (the CDN and browsers guess)"]},"assets":[],"problems":0}],"problems":2}"#
    let r = CacheCheckReport.parse(Data(json.utf8))
    expect("cache: read", "\(r?.sites.count ?? 0) \(r?.problems ?? 0) \(r?.sites[1].html.maxAge == nil)", "2 2 true")
    expect("cache: a broken answer is nil", CacheCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("cache: the headline", r!.summary, L("2 files are cached too long.", "2 Dateien werden zu lange gecacht."))
    expect("cache: durations", [CacheCheckReport.duration(30), CacheCheckReport.duration(600), CacheCheckReport.duration(3600)], ["30 s", "10 min", "1 h"])
    expect("cache: the line", CacheCheckReport.line(r!.sites[0]),
           L("HTML kept 1 h", "HTML 1 h gehalten") + "; " + L("/assets/app.css kept 365 d without a hash", "/assets/app.css 365 T ohne Hash gehalten"))
    let site = SiteCheckResult.cache(r)
    expect("site checks: only sites with problems are rows", site.rows.map(\.title), ["vercel:shop"])
    expect("site checks: a failed cache read names the command", SiteCheckResult.cache(nil).summary.contains("deploys cache-check"), true)
}
