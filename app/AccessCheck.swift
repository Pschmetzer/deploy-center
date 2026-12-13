// Deploy Center — Accessibility (`deploys access-check`, lib/x-access-check.sh): links, buttons and form fields without a
// name a screen reader could say, a viewport that blocks zooming, and heading order on the production home pages.
// Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct A11yCheckReport: Decodable, Equatable {
    struct Site: Decodable, Equatable {
        let project: String
        let url: String
        let reached: Bool
        let problems: [String]
        let notes: [String]
    }
    let sites: [Site]
    let problems: Int

    /// What `deploys access-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> A11yCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(A11yCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zum Prüfen.") }
        switch problems {
        case 0: return L("Links, buttons and form fields have names, and zooming works.", "Links, Buttons und Formularfelder haben Namen, und Zoomen geht.")
        case 1: return L("1 accessibility problem.", "1 Barrierefreiheits-Problem.")
        default: return L("\(problems) accessibility problems.", "\(problems) Barrierefreiheits-Probleme.")
        }
    }
}
