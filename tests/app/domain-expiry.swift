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

func suite_expiry_alerts() {
    func dom(_ n: String, _ d: Int?) -> DomainExpiryReport.Domain { .init(domain: n, expires: "2026-10-01T00:00:00Z", daysLeft: d, projects: [], state: "warn") }
    expect("domains daily: off, due, done today", ([(false, nil), (true, "2026-12-23"), (true, "2026-12-24")] as [(Bool, String?)]).map {
        DomainExpiryReport.dailyDue(on: $0.0, last: $0.1, today: "2026-12-24") }, [false, true, false])
    expect("expiry alerts: steps", [40, 14, 10, 7, 3, 1, 0, -2].map { ExpiryAlerts.step(daysLeft: $0) } as [Int?], [Int?.none, 14, 14, 7, 7, 1, 1, 0] as [Int?])
    let a = ExpiryAlerts.due([dom("a.example", 13), dom("b.example", 60)], said: [:])
    expect("expiry alerts: first", a.alerts.map { $0.domain.domain }, ["a.example"])
    expect("expiry alerts: not again", ExpiryAlerts.due([dom("a.example", 12)], said: a.said).alerts.count, 0)
    expect("expiry alerts: next step", ExpiryAlerts.due([dom("a.example", 6)], said: a.said).alerts.map(\.step), [7])
    expect("expiry alerts: renewed forgets", ExpiryAlerts.due([dom("a.example", 90)], said: a.said).said["a.example"] == nil, true)
    expect("expiry alerts: demo mode masks only the domain", ExpiryAlerts.text(dom("a.example", 6), step: 7, demo: true).title,
           L("\(Demo.standIn("a.example")): the registration ends in 6 days", "\(Demo.standIn("a.example")): die Registrierung endet in 6 Tagen"))
    expect("cloud hint: green is silent", CloudHint.line(level: .green, claudeSessions: 3) == nil, true)
    expect("cloud hint: red", CloudHint.line(level: .red, claudeSessions: 0) != nil, true)
}
