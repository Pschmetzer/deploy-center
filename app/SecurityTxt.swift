// Deploy Center — security.txt (`deploys security-txt`, lib/x-security-txt.sh): /.well-known/security.txt on each
// production site, with a Contact, an Expires date and not expired. Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct SecurityTxtReport: Decodable, Equatable {
    struct Site: Decodable, Equatable {
        let project: String
        let url: String
        let status: Int
        let found: Bool
        let contacts: [String]
        let expires: String?
        let daysLeft: Int?
        let problems: [String]
        let notes: [String]
    }
    let sites: [Site]
    let problems: Int
    let missing: Int

    /// What `deploys security-txt --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> SecurityTxtReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(SecurityTxtReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zum Prüfen.") }
        // Status 0: no answer, so nothing is known about the file.
        let n = sites.filter { $0.status == 0 }.count
        let silent = n == 0 ? nil : n == 1 ? L("1 site not checked (no answer).", "1 Seite nicht geprüft (keine Antwort).")
                                           : L("\(n) sites not checked (no answer).", "\(n) Seiten nicht geprüft (keine Antwort).")
        if n == sites.count, let silent { return silent }
        let head: String
        if problems > 0 {
            head = problems == 1 ? L("1 thing to fix in a security.txt.", "1 Sache in einer security.txt zu beheben.")
                                 : L("\(problems) things to fix in the security.txt files.", "\(problems) Sachen in den security.txt-Dateien zu beheben.")
        } else {
            switch missing {
            case 0: head = silent == nil ? L("Every site has a valid security.txt.", "Jede Seite hat eine gültige security.txt.")
                                         : L("Every checked site has a valid security.txt.", "Jede geprüfte Seite hat eine gültige security.txt.")
            case 1: head = L("Valid where there is one; 1 site has none.", "Gültig, wo es eine gibt; 1 Seite hat keine.")
            default: head = L("Valid where there is one; \(missing) sites have none.", "Gültig, wo es eine gibt; \(missing) Seiten haben keine.")
            }
        }
        return silent.map { head + " " + $0 } ?? head
    }
}
