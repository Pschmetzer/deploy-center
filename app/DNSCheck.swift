// Deploy Center — DNS check (`deploys dns-check`, lib/x-dns-check.sh): does each custom domain's CNAME or A record
// point at the host its project runs on? In Settings → Platforms; "Check" runs it (the Mac's own resolver).

import SwiftUI

struct DNSCheckReport: Decodable, Equatable {
    struct Answer: Decodable, Equatable { let type: String; let value: String }
    struct Domain: Decodable, Equatable {
        let host: String
        let platform: String
        let projects: [String]
        let answers: [Answer]
        let pointsTo: [String]
        let state: String
    }
    let domains: [Domain]
    let problems: Int

    /// What `deploys dns-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> DNSCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(DNSCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if domains.isEmpty { return L("No custom domain.", "Keine eigene Domain.") }
        switch problems {
        case 0: return L("Every custom domain points at its host.", "Jede eigene Domain zeigt auf ihren Host.")
        case 1: return L("1 domain does not point at its host.", "1 Domain zeigt nicht auf ihren Host.")
        default: return L("\(problems) domains do not point at their host.", "\(problems) Domains zeigen nicht auf ihren Host.")
        }
    }

    /// The rows worth showing: problems and unknown ones. Pure.
    var shown: [Domain] { domains.filter { $0.state != "ok" } }

    /// What a row says. Pure.
    static func line(_ d: Domain) -> String {
        switch d.state {
        case "elsewhere": return L("points at \(d.pointsTo.joined(separator: "/")), not \(d.platform)", "zeigt auf \(d.pointsTo.joined(separator: "/")), nicht auf \(d.platform)")
        case "none": return L("no DNS record", "kein DNS-Eintrag")
        case "unknown": return L("unknown target (a proxy?)", "unbekanntes Ziel (ein Proxy?)")
        default: return L("ok", "ok")
        }
    }
}

struct DNSCheckCard: View {
    @State private var report: DNSCheckReport?
    @State private var checking = false
    @State private var failed = false

    var body: some View {
        Section(L("DNS records", "DNS-Einträge")) {
            HStack {
                Text(report?.summary ?? L("Whether each custom domain's DNS points at the host its project runs on.",
                                          "Ob der DNS-Eintrag jeder eigenen Domain auf den Host ihres Projekts zeigt."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if failed {
                Text(L("Could not check the domains. In the terminal: deploys dns-check", "Die Domains ließen sich nicht prüfen. Im Terminal: deploys dns-check"))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            ForEach(report?.shown ?? [], id: \.host) { d in
                VStack(alignment: .leading, spacing: 2) {
                    Text(Demo.mask(d.host)).font(.callout)
                    Text(DNSCheckReport.line(d)).font(.caption)
                        .foregroundStyle(d.state == "unknown" ? Color.secondary : Color.warningText)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func check() async {
        checking = true; failed = false
        let r = DNSCheckReport.parse(try? await Tool.run(["dns-check", "--json", "--exit-zero"], timeout: 120))
        report = r; failed = r == nil; checking = false
    }
}
