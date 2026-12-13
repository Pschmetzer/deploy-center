// Deploy Center — Mixed content (`deploys mixed-content`, lib/x-mixed-content.sh): http:// scripts, styles, images and
// frames on the https production sites. Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct MixedContentReport: Decodable, Equatable {
    struct Item: Decodable, Equatable { let kind: String; let url: String }
    struct Site: Decodable, Equatable {
        let project: String
        let url: String
        let reached: Bool
        let blocked: [Item]
        let warned: [Item]
    }
    let sites: [Site]
    let blocked: Int
    let warned: Int

    /// What `deploys mixed-content --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> MixedContentReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(MixedContentReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zum Prüfen.") }
        if blocked + warned == 0 { return L("No http:// resources on the https sites.", "Keine http://-Ressourcen auf den https-Seiten.") }
        return L("\(blocked) blocked by browsers, \(warned) with a warning.", "\(blocked) vom Browser blockiert, \(warned) mit Warnung.")
    }

    /// The sites with something to look at, one line each: what is blocked first, then the first address. Pure.
    static func line(_ s: Site) -> String {
        let first = (s.blocked + s.warned).first?.url ?? ""
        return L("\(s.blocked.count) blocked, \(s.warned.count) warned", "\(s.blocked.count) blockiert, \(s.warned.count) gewarnt") + (first.isEmpty ? "" : " · " + first)
    }
}
