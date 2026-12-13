// Deploy Center — Compression (`deploys compress-check`, lib/x-compress-check.sh): brotli or gzip on the production home
// pages and their same-site scripts and style sheets. Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct CompressCheckReport: Decodable, Equatable {
    struct File: Decodable, Equatable {
        let url: String
        let encoding: String
        let bytes: Int
        let problems: [String]
        let notes: [String]
    }
    struct Site: Decodable, Equatable {
        let project: String
        let url: String
        let reached: Bool
        let files: [File]
        let problems: Int
    }
    let sites: [Site]
    let problems: Int

    /// What `deploys compress-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> CompressCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(CompressCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zum Prüfen.") }
        switch problems {
        case 0: return L("Text files are sent compressed.", "Textdateien werden komprimiert gesendet.")
        case 1: return L("1 file is sent uncompressed.", "1 Datei wird unkomprimiert gesendet.")
        default: return L("\(problems) files are sent uncompressed.", "\(problems) Dateien werden unkomprimiert gesendet.")
        }
    }

    /// The uncompressed files of a site, one line: "/app.js (47 KB), / (20 KB)". Pure.
    static func line(_ s: Site) -> String {
        s.files.filter { !$0.problems.isEmpty }.map { f in
            let path = f.url.replacingOccurrences(of: #"^https?://[^/]+"#, with: "", options: .regularExpression)
            return "\(path.isEmpty ? "/" : path) (\(max(1, f.bytes / 1024)) KB)"
        }.joined(separator: ", ")
    }
}
