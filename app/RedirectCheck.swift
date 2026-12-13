// Deploy Center — Redirects (`deploys redirect-check`, lib/x-redirect-check.sh): does http:// and the www/apex twin of
// each custom domain lead to one https address? Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct RedirectCheckReport: Decodable, Equatable {
    struct Domain: Decodable, Equatable {
        let platform: String
        let name: String
        let host: String
        let twin: String
        let canonical: String?
        let problems: [String]
        let state: String
    }
    let domains: [Domain]
    let problems: Int

    /// What `deploys redirect-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> RedirectCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(RedirectCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if domains.isEmpty { return L("No custom domain.", "Keine eigene Domain.") }
        switch problems {
        case 0: return L("Every domain leads to one https address.", "Jede Domain führt zu einer https-Adresse.")
        case 1: return L("1 domain redirects badly.", "1 Domain leitet schlecht weiter.")
        default: return L("\(problems) domains redirect badly.", "\(problems) Domains leiten schlecht weiter.")
        }
    }

    /// One problem in plain words. Pure.
    static func problem(_ p: String) -> String {
        if p == "no https redirect" { return L("http:// does not go to https://", "http:// führt nicht zu https://") }
        if p.hasPrefix("no https redirect on ") { return L("http:// of \(p.dropFirst(21)) does not go to https://", "http:// von \(p.dropFirst(21)) führt nicht zu https://") }
        if p.hasPrefix("split: ") { return L("two addresses: ", "zwei Adressen: ") + p.dropFirst(7) }
        return p
    }
}
