// TLS (TLSCheck.swift, `deploys tls-check`) and its row in the Site checks card (SiteChecks.swift).
import Foundation

func suite_tls_check() {
    let json = #"{"sites":[{"project":"netlify:docs","url":"https://docs.example.com","reached":true,"http":"1.1","h3":false,"tls13":false,"oldTls":true,"problems":["accepts TLS 1.0 or 1.1, which browsers dropped in 2020"],"notes":["no TLS 1.3 (faster handshakes, stronger ciphers)"]},{"project":"vercel:shop","url":"https://example.com","reached":true,"http":"2","h3":true,"tls13":true,"oldTls":false,"problems":[],"notes":[]}],"problems":1}"#
    let r = TLSCheckReport.parse(Data(json.utf8))
    expect("tls: read", "\(r?.sites.count ?? 0) \(r?.problems ?? 0)", "2 1")
    expect("tls: a broken answer is nil", TLSCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("tls: the headline", r!.summary, L("1 site still accepts TLS 1.0 or 1.1.", "1 Seite nimmt noch TLS 1.0 oder 1.1 an."))
    expect("tls: an old site", TLSCheckReport.line(r!.sites[0]), "HTTP/1.1, " + L("no TLS 1.3", "kein TLS 1.3") + ", " + L("TLS 1.0/1.1 accepted", "TLS 1.0/1.1 angenommen"))
    expect("tls: a modern site", TLSCheckReport.line(r!.sites[1]), "HTTP/2 (+ HTTP/3), TLS 1.3")
    let site = SiteCheckResult.tls(r)
    expect("site checks: only sites with problems are rows", site.rows.map(\.title), ["netlify:docs"])
    expect("site checks: a failed TLS read names the command", SiteCheckResult.tls(nil).summary.contains("deploys tls-check"), true)
    // Sites that were not reached are no all-clear: the card says how many and lists each one.
    let down = #"{"sites":[{"project":"vercel:a","url":"https://a.example.com","reached":false,"http":"","h3":false,"tls13":false,"oldTls":false,"problems":[],"notes":[]},{"project":"vercel:b","url":"https://b.example.com","reached":true,"http":"2","h3":false,"tls13":true,"oldTls":false,"problems":[],"notes":[]}],"problems":0}"#
    let d = SiteCheckResult.tls(TLSCheckReport.parse(Data(down.utf8)))
    expect("tls: an unreached site is a row", d.rows.map(\.title), ["vercel:a"])
    expect("tls: the headline counts it", d.summary.contains(L("1 page not checked.", "1 Seite nicht geprüft.")), true)
    let none = #"{"sites":[{"project":"vercel:a","url":"https://a.example.com","reached":false,"http":"","h3":false,"tls13":false,"oldTls":false,"problems":[],"notes":[]}],"problems":0}"#
    expect("tls: only unreached sites give no all-clear", SiteCheckResult.tls(TLSCheckReport.parse(Data(none.utf8))).summary, L("1 page not checked.", "1 Seite nicht geprüft."))
}
