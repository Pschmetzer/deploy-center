// Security headers (HeadersCheck.swift, `deploys headers-check`): reading the report, the missing headers, the headline.
import Foundation

func suite_headers_check() {
    let json = #"{"sites":[{"platform":"netlify","name":"docs","url":"https://docs.example.com","grade":"F","score":0,"hstsMaxAge":86400,"leaks":[],"missing":["hsts","frames"],"state":"weak"},{"platform":"vercel","name":"shop","url":"https://shop.example.com","grade":"A","score":6,"hstsMaxAge":63072000,"leaks":[],"missing":[],"state":"ok"}],"weak":1}"#
    let r = HeadersCheckReport.parse(Data(json.utf8))
    expect("headers check: read", "\(r?.sites.count ?? 0) \(r?.weak ?? 0)", "2 1")
    expect("headers check: a broken answer is nil", HeadersCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("headers check: missing", HeadersCheckReport.missing(r!.sites[0]), L("HSTS, frame protection", "HSTS, Einbettungsschutz"))
    expect("headers check: the headline", r!.summary, L("1 sites have neither HSTS nor frame protection.", "1 Seiten haben weder HSTS noch Schutz vor Einbettung."))
}
