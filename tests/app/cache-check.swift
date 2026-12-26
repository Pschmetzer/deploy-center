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

    // The same results per project (SiteProjects.swift).
    let other = SiteCheckResult(id: "dns", title: "DNS", summary: "", rows: [
        SiteCheckResult.Row(title: "example.com", detail: "elsewhere", warn: true, project: "vercel:shop"),
        SiteCheckResult.Row(title: "blog.example.net", detail: "unknown", warn: false, project: "render:blog")], failed: false)
    let by = SiteProject.group([site, other])
    expect("site projects: most red first", by.map { "\($0.id) \($0.red)/\($0.points.count)" }, ["vercel:shop 2/2", "render:blog 0/1"])
    expect("site projects: the task holds the red points only", SiteProject.task(by).map { $0.contains("example.com") && !$0.contains("blog") } ?? false, true)
    expect("site projects: nothing red, no task", SiteProject.task([by[1]]) == nil, true)
}
