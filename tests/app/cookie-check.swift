// Cookies (CookieCheck.swift, `deploys cookie-check`) and its row in the Site checks card (SiteChecks.swift).
import Foundation

func suite_cookie_check() {
    let json = #"{"sites":[{"project":"vercel:shop","url":"https://example.com","reached":true,"weak":1,"cookies":[{"name":"session_id","secure":true,"httpOnly":false,"sameSite":"lax","problems":["session cookie readable by scripts (no HttpOnly)"],"notes":[],"state":"weak"},{"name":"consent","secure":true,"httpOnly":false,"sameSite":"lax","problems":[],"notes":["readable by scripts"],"state":"ok"}]},{"project":"render:api","url":"https://api.example.net","reached":true,"weak":0,"cookies":[]}],"cookies":2,"weak":1}"#
    let r = CookieCheckReport.parse(Data(json.utf8))
    expect("cookies: read", "\(r?.sites.count ?? 0) \(r?.cookies ?? 0) \(r?.weak ?? 0)", "2 2 1")
    expect("cookies: a broken answer is nil", CookieCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("cookies: the headline", r!.summary, L("1 of 2 cookies are weak.", "1 von 2 Cookies sind schwach."))
    expect("cookies: the line", CookieCheckReport.line(r!.sites[0]), "session_id: " + L("session cookie readable by scripts (no HttpOnly)", "Sitzungs-Cookie für Skripte lesbar (kein HttpOnly)"))
    expect("cookies: an unknown problem stays", CookieCheckReport.problem("odd"), "odd")
    let site = SiteCheckResult.cookies(r)
    expect("site checks: only sites with weak cookies are rows", site.rows.map(\.title), ["vercel:shop"])
    expect("site checks: a failed cookie read names the command", SiteCheckResult.cookies(nil).summary.contains("deploys cookie-check"), true)
    let none = CookieCheckReport.parse(Data(#"{"sites":[{"project":"a:b","url":"https://b.example","reached":true,"weak":0,"cookies":[]}],"cookies":0,"weak":0}"#.utf8))
    expect("cookies: no cookie", none?.summary ?? "nil", L("The home pages set no cookie.", "Die Startseiten setzen kein Cookie."))
}
