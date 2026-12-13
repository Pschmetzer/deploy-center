// Domain registrations (DomainExpiry.swift, `deploys domains-expiry`): reading the report, the headline, the lines.
import Foundation

func suite_domain_expiry() {
    let json = #"{"warnDays":30,"domains":[{"domain":"old-shop.dev","expires":"2026-09-01T00:00:00Z","daysLeft":-21,"projects":["vercel:legacy"],"hosts":["old-shop.dev"],"state":"expired"},{"domain":"example.com","expires":"2026-10-01T00:00:00Z","daysLeft":9,"projects":["netlify:docs","vercel:shop"],"hosts":["shop.example.com"],"state":"warn"},{"domain":"nobody.example","expires":null,"daysLeft":null,"projects":["vercel:odd"],"hosts":["nobody.example"],"state":"unknown"}],"problems":2}"#
    let r = DomainExpiryReport.parse(Data(json.utf8))
    expect("domain expiry: read", r?.domains.map(\.domain) ?? [], ["old-shop.dev", "example.com", "nobody.example"])
    expect("domain expiry: a broken answer is nil", DomainExpiryReport.parse(Data("{}".utf8)) == nil, true)
    expect("domain expiry: headline", r?.summary ?? "", L("2 domains need renewing.", "2 Domains müssen verlängert werden."))
    expect("domain expiry: ran out", DomainExpiryReport.line(r!.domains[0]), L("old-shop.dev – ran out 21 days ago", "old-shop.dev – seit 21 Tagen abgelaufen"))
    expect("domain expiry: soon", DomainExpiryReport.line(r!.domains[1]), L("example.com – 9 days (2026-10-01)", "example.com – 9 Tage (2026-10-01)"))
    expect("domain expiry: unknown", DomainExpiryReport.line(r!.domains[2]), L("nobody.example – unknown", "nobody.example – unbekannt"))
    expect("domain expiry: none", DomainExpiryReport(warnDays: 30, domains: [], problems: 0).summary, L("No custom domain.", "Keine eigene Domain."))
}
