// Deploy Center — Images (`deploys image-check`, lib/x-image-check.sh): the <img> tags of each production home page:
// alt text, broken, over 500 KB. Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct ImageCheckReport: Decodable, Equatable {
    struct Image: Decodable, Equatable {
        let src: String
        let alt: String
        let sized: Bool
        let status: Int
        let bytes: Int
        let problems: [String]
        let notes: [String]
    }
    struct Site: Decodable, Equatable {
        let project: String
        let url: String
        let reached: Bool
        let images: [Image]
        let problems: Int
        let notes: Int
    }
    let sites: [Site]
    let problems: Int
    let images: Int

    /// What `deploys image-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> ImageCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(ImageCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zum Prüfen.") }
        switch problems {
        case 0: return L("\(images) images, each with alt text, loading, under 500 KB.", "\(images) Bilder, jedes mit Alt-Text, ladend, unter 500 KB.")
        case 1: return L("1 image problem.", "1 Bild-Problem.")
        default: return L("\(problems) image problems.", "\(problems) Bild-Probleme.")
        }
    }

    /// What is wrong on a site, one line: "3 without alt text, 1 broken, 1 over 500 KB". Pure.
    static func line(_ s: Site) -> String {
        let noAlt = s.images.filter { $0.alt == "missing" }.count
        let broken = s.images.filter { $0.problems.contains { $0.hasPrefix("does not load") } }.count
        let big = s.images.filter { $0.bytes > 512_000 }.count
        var parts: [String] = []
        if noAlt > 0 { parts.append(L("\(noAlt) without alt text", "\(noAlt) ohne Alt-Text")) }
        if broken > 0 { parts.append(L("\(broken) broken", "\(broken) kaputt")) }
        if big > 0 { parts.append(L("\(big) over 500 KB", "\(big) über 500 KB")) }
        return parts.joined(separator: ", ")
    }
}
