// Deploy Center — Head tags (`deploys meta-check`, lib/x-meta-check.sh): title, viewport, canonical link and the link
// preview tags of the production home pages. Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct MetaCheckReport: Decodable, Equatable {
    struct Meta: Decodable, Equatable {
        let title: String?
        let lang: String?
        let description: String?
        let viewport: String?
        let canonical: String?
        let ogTitle: String?
        let ogImage: String?
    }
    struct Site: Decodable, Equatable {
        let project: String
        let url: String
        let reached: Bool
        let meta: Meta?
        let problems: [String]
        let notes: [String]
    }
    let sites: [Site]
    let problems: Int
    let notes: Int

    /// What `deploys meta-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> MetaCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(MetaCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zum Prüfen.") }
        switch problems {
        case 0: return L("Title, viewport, canonical and preview image in order.", "Titel, Viewport, Canonical und Vorschaubild in Ordnung.")
        case 1: return L("1 head tag to fix.", "1 Head-Tag zu reparieren.")
        default: return L("\(problems) head tags to fix.", "\(problems) Head-Tags zu reparieren.")
        }
    }

    /// One problem in plain words. Pure.
    static func problem(_ p: String) -> String {
        if p == "no <title>" { return L("no <title>", "kein <title>") }
        if p.hasPrefix("no viewport") { return L("no viewport: phones show the desktop layout", "kein Viewport: Telefone zeigen das Desktop-Layout") }
        if p.hasPrefix("canonical link to another host: ") { return L("canonical points to ", "Canonical zeigt auf ") + p.dropFirst(32) }
        if p.hasPrefix("og:image does not load") { return L("the preview image does not load", "das Vorschaubild lädt nicht") }
        return p
    }
}
