// Deploy Center — TLS (`deploys tls-check`, lib/x-tls-check.sh): which TLS and HTTP versions the production sites speak,
// and whether one still accepts TLS 1.0 or 1.1. Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct TLSCheckReport: Decodable, Equatable {
    struct Site: Decodable, Equatable {
        let project: String
        let url: String
        let reached: Bool
        let http: String
        let h3: Bool
        let tls13: Bool
        let oldTls: Bool
        let problems: [String]
        let notes: [String]
    }
    let sites: [Site]
    let problems: Int

    /// What `deploys tls-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> TLSCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(TLSCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zum Prüfen.") }
        switch problems {
        case 0: return L("No site accepts TLS 1.0 or 1.1.", "Keine Seite nimmt TLS 1.0 oder 1.1 an.")
        case 1: return L("1 site still accepts TLS 1.0 or 1.1.", "1 Seite nimmt noch TLS 1.0 oder 1.1 an.")
        default: return L("\(problems) sites still accept TLS 1.0 or 1.1.", "\(problems) Seiten nehmen noch TLS 1.0 oder 1.1 an.")
        }
    }

    /// What a site speaks, one line: "HTTP/2, TLS 1.3, TLS 1.0/1.1 accepted". Pure.
    static func line(_ s: Site) -> String {
        var parts = ["HTTP/\(s.http)" + (s.h3 ? " (+ HTTP/3)" : "")]
        parts.append(s.tls13 ? "TLS 1.3" : L("no TLS 1.3", "kein TLS 1.3"))
        if s.oldTls { parts.append(L("TLS 1.0/1.1 accepted", "TLS 1.0/1.1 angenommen")) }
        return parts.joined(separator: ", ")
    }
}
