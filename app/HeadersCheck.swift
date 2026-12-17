// Deploy Center — Security headers (`deploys headers-check`, lib/x-headers-check.sh): HSTS, CSP, nosniff, frame
// protection, Referrer- and Permissions-Policy of each production site, graded A to F. Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct HeadersCheckReport: Decodable, Equatable {
    struct Site: Decodable, Equatable {
        let platform: String
        let name: String
        let url: String
        let grade: String?
        let missing: [String]
        let state: String
    }
    let sites: [Site]
    let weak: Int

    /// What `deploys headers-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> HeadersCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(HeadersCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zu prüfen.") }
        let graded = sites.compactMap(\.grade)
        let a = graded.filter { $0 == "A" }.count
        if weak == 0 { return L("\(a) of \(graded.count) sites send all six security headers.", "\(a) von \(graded.count) Seiten senden alle sechs Sicherheits-Header.") }
        return weak == 1 ? L("1 site has neither HSTS nor frame protection.", "1 Seite hat weder HSTS noch Schutz vor Einbettung.")
                         : L("\(weak) sites have neither HSTS nor frame protection.", "\(weak) Seiten haben weder HSTS noch Schutz vor Einbettung.")
    }

    /// The missing headers in plain words. Pure.
    static func missing(_ s: Site) -> String {
        s.missing.map { m -> String in
            switch m {
            case "hsts": return "HSTS"
            case "csp": return "CSP"
            case "nosniff": return "nosniff"
            case "frames": return L("frame protection", "Einbettungsschutz")
            case "referrer": return "Referrer-Policy"
            case "permissions": return "Permissions-Policy"
            default: return m
            }
        }.joined(separator: ", ")
    }
}
