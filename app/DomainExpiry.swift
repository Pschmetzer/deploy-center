// Deploy Center — Domain registrations (`deploys domains-expiry`, lib/x-domains-expiry.sh): when the registration of
// each custom domain runs out, from RDAP, soonest first. In Settings → Platforms; "Check" runs the read. Only domain
// names leave the Mac (to rdap.org), and only on that click.

import SwiftUI

struct DomainExpiryReport: Decodable, Equatable {
    struct Domain: Decodable, Equatable {
        let domain: String
        let expires: String?
        let daysLeft: Int?
        let projects: [String]
        let state: String
    }
    let warnDays: Int
    let domains: [Domain]
    let problems: Int

    /// What `deploys domains-expiry --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> DomainExpiryReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(DomainExpiryReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if domains.isEmpty { return L("No custom domain.", "Keine eigene Domain.") }
        switch problems {
        case 0: return L("No registration runs out within \(warnDays) days.", "Keine Registrierung läuft in \(warnDays) Tagen aus.")
        case 1: return L("1 domain needs renewing.", "1 Domain muss verlängert werden.")
        default: return L("\(problems) domains need renewing.", "\(problems) Domains müssen verlängert werden.")
        }
    }

    /// "example.com – 9 days (2026-10-01)". Pure.
    static func line(_ d: Domain) -> String {
        let when: String
        if let n = d.daysLeft {
            when = n < 0 ? L("ran out \(-n) \(n == -1 ? "day" : "days") ago", "seit \(-n) \(n == -1 ? "Tag" : "Tagen") abgelaufen")
                         : L("\(n) \(n == 1 ? "day" : "days")", "\(n) \(n == 1 ? "Tag" : "Tage")") + (d.expires.map { " (\($0.prefix(10)))" } ?? "")
        } else { when = L("unknown", "unbekannt") }
        return "\(d.domain) – \(when)"
    }
}

struct DomainExpiryCard: View {
    @State private var report: DomainExpiryReport?
    @State private var checking = false
    @State private var failed = false

    var body: some View {
        Section(L("Domain registrations", "Domain-Registrierungen")) {
            HStack {
                Text(report?.summary ?? L("When each custom domain runs out at its registrar (asks rdap.org with the domain names).",
                                          "Wann jede eigene Domain beim Registrar ausläuft (fragt rdap.org mit den Domainnamen)."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if failed {
                Text(L("Could not read the domains. In the terminal: deploys domains-expiry", "Die Domains ließen sich nicht lesen. Im Terminal: deploys domains-expiry"))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            ForEach(report?.domains ?? [], id: \.domain) { d in
                VStack(alignment: .leading, spacing: 2) {
                    Text(Demo.on ? Demo.mask(d.domain) : DomainExpiryReport.line(d)).font(.callout)
                        .foregroundStyle(d.state == "warn" || d.state == "expired" ? Color.warningText : Color.primary)
                    Text(d.projects.map { Demo.mask($0) }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func check() async {
        checking = true; failed = false
        // --exit-zero: "one needs renewing" is an answer here, not a failure.
        let r = DomainExpiryReport.parse(try? await Tool.run(["domains-expiry", "--json", "--exit-zero"], timeout: 180))
        report = r; failed = r == nil; checking = false
        if let r { ExpiryAlerts.announce(r) }
    }
}
