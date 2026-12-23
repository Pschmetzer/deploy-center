// Deploy Center — Search engines (`deploys seo-check`, lib/x-seo-check.sh): production sites hidden from search
// engines by accident (a noindex, or a robots.txt that disallows everything). Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct SEOCheckReport: Decodable, Equatable {
    struct Site: Decodable, Equatable {
        let platform: String
        let name: String
        let url: String
        let hidden: [String]
        let notes: [String]
        let state: String
    }
    let sites: [Site]
    let hidden: Int

    /// What `deploys seo-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> SEOCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(SEOCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zu prüfen.") }
        let n = sites.filter { $0.state == "down" }.count
        let missed = n == 0 ? nil : n == 1 ? L("1 site not checked (no answer or HTTP error).", "1 Seite nicht geprüft (keine Antwort oder HTTP-Fehler).")
                                           : L("\(n) sites not checked (no answer or HTTP error).", "\(n) Seiten nicht geprüft (keine Antwort oder HTTP-Fehler).")
        if n == sites.count, let missed { return missed }
        let head: String
        switch hidden {
        case 0: head = missed == nil ? L("Every production site can be indexed.", "Jede Produktionsseite kann indexiert werden.")
                                     : L("Every checked production site can be indexed.", "Jede geprüfte Produktionsseite kann indexiert werden.")
        case 1: head = L("1 production site is hidden from search engines.", "1 Produktionsseite ist vor Suchmaschinen versteckt.")
        default: head = L("\(hidden) production sites are hidden from search engines.", "\(hidden) Produktionsseiten sind vor Suchmaschinen versteckt.")
        }
        return missed.map { head + " " + $0 } ?? head
    }

    /// Why a site could not be checked: "no answer" or "HTTP 503". Pure.
    static func unchecked(_ s: Site) -> String {
        let why = s.notes.first ?? "no answer"
        return L("not checked: ", "nicht geprüft: ") + (why == "no answer" ? L("no answer", "keine Antwort") : why)
    }

    /// Why a site is hidden, in the user's language. Pure.
    static func reason(_ s: Site) -> String {
        s.hidden.map { h -> String in
            switch h {
            case "noindex header": return L("noindex header", "noindex-Header")
            case "noindex meta tag": return L("noindex meta tag", "noindex-Meta-Tag")
            case "robots.txt disallows all": return L("robots.txt disallows all", "robots.txt sperrt alles")
            default: return h
            }
        }.joined(separator: ", ")
    }
}
