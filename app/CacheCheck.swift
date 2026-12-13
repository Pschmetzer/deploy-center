// Deploy Center — Caching (`deploys cache-check`, lib/x-cache-check.sh): Cache-Control of the production home pages and
// their same-site scripts and style sheets; does a deploy reach browsers at once? Shown in the Site checks card
// (SiteChecks.swift).

import Foundation

struct CacheCheckReport: Decodable, Equatable {
    struct Entry: Decodable, Equatable {
        let cacheControl: String
        let maxAge: Int?
        let problems: [String]
        let notes: [String]
    }
    struct Asset: Decodable, Equatable {
        let url: String
        let cacheControl: String
        let maxAge: Int?
        let hashed: Bool
        let problems: [String]
        let notes: [String]
    }
    struct Site: Decodable, Equatable {
        let project: String
        let url: String
        let reached: Bool
        let html: Entry
        let assets: [Asset]
        let problems: Int
    }
    let sites: [Site]
    let problems: Int

    /// What `deploys cache-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> CacheCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(CacheCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zum Prüfen.") }
        switch problems {
        case 0: return L("A deploy reaches browsers at once.", "Ein Deploy erreicht die Browser sofort.")
        case 1: return L("1 file is cached too long.", "1 Datei wird zu lange gecacht.")
        default: return L("\(problems) files are cached too long.", "\(problems) Dateien werden zu lange gecacht.")
        }
    }

    /// A duration in words: 3600 → "1 h", 31536000 → "365 d". Pure.
    static func duration(_ s: Int) -> String {
        if s >= 86400 { return L("\(s / 86400) d", "\(s / 86400) T") }
        if s >= 3600 { return "\(s / 3600) h" }
        if s >= 60 { return "\(s / 60) min" }
        return "\(s) s"
    }

    /// What is cached too long on a site, one line. Pure.
    static func line(_ s: Site) -> String {
        var parts: [String] = []
        if !s.html.problems.isEmpty, let age = s.html.maxAge { parts.append(L("HTML kept \(duration(age))", "HTML \(duration(age)) gehalten")) }
        for a in s.assets where !a.problems.isEmpty {
            let path = a.url.replacingOccurrences(of: #"^https?://[^/]+"#, with: "", options: .regularExpression)
            parts.append(L("\(path) kept \(duration(a.maxAge ?? 0)) without a hash", "\(path) \(duration(a.maxAge ?? 0)) ohne Hash gehalten"))
        }
        return parts.joined(separator: "; ")
    }
}
