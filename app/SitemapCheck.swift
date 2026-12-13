// Deploy Center — Sitemap (`deploys sitemap-check`, lib/x-sitemap-check.sh): each production sitemap found, readable,
// its addresses on the site and answering 200. Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct SitemapCheckReport: Decodable, Equatable {
    struct Site: Decodable, Equatable {
        let project: String
        let url: String
        let state: String
        let sitemap: String?
        let count: Int
        let lastmodDays: Int?
        let problems: [String]
        let notes: [String]
    }
    let sites: [Site]
    let problems: Int
    let without: Int

    /// What `deploys sitemap-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> SitemapCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(SitemapCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zum Prüfen.") }
        if problems > 0 {
            return problems == 1 ? L("1 sitemap problem.", "1 Sitemap-Problem.") : L("\(problems) sitemap problems.", "\(problems) Sitemap-Probleme.")
        }
        switch without {
        case 0: return L("Every site has a sitemap, and its addresses answer.", "Jede Seite hat eine Sitemap, und ihre Adressen antworten.")
        case 1: return L("In order where there is one; 1 site has none.", "In Ordnung, wo es eine gibt; 1 Seite hat keine.")
        default: return L("In order where there is one; \(without) sites have none.", "In Ordnung, wo es eine gibt; \(without) Seiten haben keine.")
        }
    }
}
