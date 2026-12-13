// Deploy Center — Cookies (`deploys cookie-check`, lib/x-cookie-check.sh): Secure, HttpOnly and SameSite of the cookies
// the production sites set. Only names, never a value. Shown in the Site checks card (SiteChecks.swift).

import Foundation

struct CookieCheckReport: Decodable, Equatable {
    struct Cookie: Decodable, Equatable {
        let name: String
        let secure: Bool
        let httpOnly: Bool
        let sameSite: String
        let problems: [String]
        let notes: [String]
        let state: String
    }
    struct Site: Decodable, Equatable {
        let project: String
        let url: String
        let reached: Bool
        let cookies: [Cookie]
        let weak: Int
    }
    let sites: [Site]
    let cookies: Int
    let weak: Int

    /// What `deploys cookie-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> CookieCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(CookieCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zum Prüfen.") }
        if cookies == 0 { return L("The home pages set no cookie.", "Die Startseiten setzen kein Cookie.") }
        if weak == 0 { return L("\(cookies) cookies, none weak.", "\(cookies) Cookies, keines schwach.") }
        return L("\(weak) of \(cookies) cookies are weak.", "\(weak) von \(cookies) Cookies sind schwach.")
    }

    /// One problem in plain words. Pure.
    static func problem(_ p: String) -> String {
        switch p {
        case "not Secure": return L("not Secure", "nicht Secure")
        case "session cookie readable by scripts (no HttpOnly)": return L("session cookie readable by scripts (no HttpOnly)", "Sitzungs-Cookie für Skripte lesbar (kein HttpOnly)")
        case "SameSite=None without Secure is refused by browsers": return L("SameSite=None without Secure is refused by browsers", "SameSite=None ohne Secure lehnen Browser ab")
        default: return p
        }
    }

    /// The weak cookies of a site, one line: "name: problem; problem, name: …". Pure.
    static func line(_ s: Site) -> String {
        s.cookies.filter { $0.state == "weak" }.map { "\($0.name): " + $0.problems.map(problem).joined(separator: "; ") }.joined(separator: ", ")
    }
}
