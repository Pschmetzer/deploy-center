// DNS check (DNSCheck.swift, `deploys dns-check`): reading the report, the rows shown, the lines.
import Foundation

func suite_dns_check() {
    let json = #"{"domains":[{"host":"moved.example.com","platform":"vercel","projects":["vercel:moved"],"answers":[{"type":"cname","value":"acme.netlify.app"}],"pointsTo":["netlify"],"state":"elsewhere"},{"host":"shop.example.com","platform":"vercel","projects":["vercel:shop"],"answers":[{"type":"cname","value":"cname.vercel-dns.com"}],"pointsTo":["vercel"],"state":"ok"}],"problems":1}"#
    let r = DNSCheckReport.parse(Data(json.utf8))
    expect("dns check: read", "\(r?.domains.count ?? 0) \(r?.problems ?? 0)", "2 1")
    expect("dns check: a broken answer is nil", DNSCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("dns check: only problems are shown", r?.shown.map(\.host) ?? [], ["moved.example.com"])
    expect("dns check: elsewhere", DNSCheckReport.line(r!.domains[0]), L("points at netlify, not vercel", "zeigt auf netlify, nicht auf vercel"))
    expect("dns check: the headline", r!.summary, L("1 domain does not point at its host.", "1 Domain zeigt nicht auf ihren Host."))
}
