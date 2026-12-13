// Mixed content (MixedContent.swift, `deploys mixed-content`) and its row in the Site checks card (SiteChecks.swift).
import Foundation

func suite_mixed_content() {
    let json = #"{"sites":[{"project":"vercel:shop","url":"https://example.com","reached":true,"blocked":[{"kind":"script","url":"http://cdn.example.org/a.js"}],"warned":[{"kind":"image","url":"http://img.example.org/b.png"}]},{"project":"render:api","url":"https://api.example.net","reached":true,"blocked":[],"warned":[]}],"blocked":1,"warned":1}"#
    let r = MixedContentReport.parse(Data(json.utf8))
    expect("mixed: read", "\(r?.sites.count ?? 0) \(r?.blocked ?? 0) \(r?.warned ?? 0)", "2 1 1")
    expect("mixed: a broken answer is nil", MixedContentReport.parse(Data("[]".utf8)) == nil, true)
    expect("mixed: the headline", r!.summary, L("1 blocked by browsers, 1 with a warning.", "1 vom Browser blockiert, 1 mit Warnung."))
    expect("mixed: the line names the first address", MixedContentReport.line(r!.sites[0]).hasSuffix("http://cdn.example.org/a.js"), true)
    let site = SiteCheckResult.mixed(r)
    expect("site checks: only sites with findings are rows", site.rows.map(\.title), ["vercel:shop"])
    expect("site checks: blocked warns", site.rows.first?.warn ?? false, true)
    expect("site checks: a failed mixed read names the command", SiteCheckResult.mixed(nil).summary.contains("deploys mixed-content"), true)
    let none = MixedContentReport.parse(Data(#"{"sites":[],"blocked":0,"warned":0}"#.utf8))
    expect("mixed: nothing to check", none?.summary ?? "nil", L("No production address to check.", "Keine Produktionsadresse zum Prüfen."))
}
