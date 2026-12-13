// Deploy Center — DNS check (`deploys dns-check`, lib/x-dns-check.sh): does each custom domain's CNAME or A record
// point at the host its project runs on? Shown in the Site checks card (SiteChecks.swift).

import Foundation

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
