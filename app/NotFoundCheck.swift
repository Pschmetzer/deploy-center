// Deploy Center — Missing pages (`deploys notfound-check`, lib/x-notfound-check.sh): does a made-up path on each
// production site answer 404, or 200 (a soft 404) or a server error? Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct NotFoundCheckReport: Decodable, Equatable {
    struct Site: Decodable, Equatable {
        let project: String
        let url: String
        let status: Int
        let state: String
        let redirects: Int
        let problems: [String]
        let notes: [String]
    }
    let sites: [Site]
    let problems: Int

    /// What `deploys notfound-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> NotFoundCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(NotFoundCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zum Prüfen.") }
        switch problems {
        case 0: return L("A missing page answers 404 everywhere.", "Eine fehlende Seite antwortet überall mit 404.")
        case 1: return L("1 site does not answer 404 for a missing page.", "1 Seite antwortet auf eine fehlende Seite nicht mit 404.")
        default: return L("\(problems) sites do not answer 404 for a missing page.", "\(problems) Seiten antworten auf eine fehlende Seite nicht mit 404.")
        }
    }

    /// What a missing page gets, one line: "200, a soft 404" or "502, a server error". Pure.
    static func line(_ s: Site) -> String {
        switch s.state {
        case "soft": return s.redirects > 0
            ? L("\(s.status) after a redirect, a soft 404", "\(s.status) nach einer Weiterleitung, ein Soft-404")
            : L("\(s.status), a soft 404", "\(s.status), ein Soft-404")
        case "error": return L("\(s.status), a server error", "\(s.status), ein Serverfehler")
        default: return "\(s.status)"
        }
    }
}
