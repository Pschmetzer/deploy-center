// Deploy Center for iPhone — who the keys belong to (IDEEN-74 H 581–584, 627, 633, 634): "signed in as" per host with
// the login, the domain of the e-mail address (never the whole address) and the team; the MDM's allowed e-mail domains;
// a different login than last time (the wrong account pasted); and a host that suddenly refuses a key that worked
// (the person was removed: the cached data of that account is cleared). Pure logic, Foundation only.

import Foundation

enum AccountIdentity {
    struct Account: Codable, Equatable {
        var host: String          // Vercel, Render, GitHub
        var login: String
        var emailDomain: String?
        var team: String?
    }

    /// One host on the page "Who am I where": what it says about the key, or why it could not be asked.
    struct Row: Equatable { var host: String; var ok: Bool; var text: String }

    /// The page as text to send an admin: the iPhone's role, then each host. Never a key.
    static func report(_ rows: [Row], role: String) -> String {
        ([L("Role on this iPhone: \(role)", "Rolle auf diesem iPhone: \(role)")] + rows.map { $0.host + "\n" + $0.text }).joined(separator: "\n\n")
    }

    /// "dev@example.TEST" → "example.test"; nil when it is no address.
    static func domain(ofEmail e: String?) -> String? {
        guard let e = e?.trimmingCharacters(in: .whitespacesAndNewlines), let at = e.lastIndex(of: "@") else { return nil }
        let d = e[e.index(after: at)...].lowercased()
        guard !d.isEmpty, d.contains("."), !d.hasPrefix("."), !d.hasSuffix("."), e.firstIndex(of: "@") == at,
              d.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else { return nil }
        return d
    }

    /// Whether a domain is one of the allowed ones (or below one: "eu.example.com" under "example.com").
    static func domainAllowed(_ domain: String?, allowed: [String]?) -> Bool {
        guard let allowed, !allowed.isEmpty else { return true }
        guard let d = domain?.lowercased() else { return false }
        return allowed.contains { a in let a = a.lowercased(); return d == a || d.hasSuffix("." + a) }
    }

    /// "Signed in as dev-one (example.com, team acme)".
    static func text(_ a: Account) -> String {
        var extra: [String] = []
        if let d = a.emailDomain { extra.append(d) }
        if let t = a.team { extra.append(L("team \(t)", "Team \(t)")) }
        return L("Signed in as \(a.login)", "Angemeldet als \(a.login)") + (extra.isEmpty ? "" : " (" + extra.joined(separator: ", ") + ")")
    }

    /// The MDM allows only company addresses: the warning for an account with another domain, else nil.
    static func domainProblem(_ a: Account, allowed: [String]?) -> String? {
        guard !domainAllowed(a.emailDomain, allowed: allowed) else { return nil }
        let d = a.emailDomain ?? L("no known address", "keine bekannte Adresse")
        return L("\(a.host): this account (\(d)) is not a company account. Your organization allows only \((allowed ?? []).joined(separator: ", ")).",
                 "\(a.host): dieses Konto (\(d)) ist kein Firmenkonto. Deine Organisation erlaubt nur \((allowed ?? []).joined(separator: ", ")).")
    }

    /// Another login than last time on a host: the hint (and an audit entry "identity.changed"), else nil.
    static func changed(previous: Account?, now current: Account) -> String? {
        guard let p = previous, p.host == current.host, p.login.lowercased() != current.login.lowercased() else { return nil }
        return L("\(current.host): the key now belongs to \(current.login), before it was \(p.login). Is it the right account?",
                 "\(current.host): der Schlüssel gehört jetzt \(current.login), vorher war es \(p.login). Ist es das richtige Konto?")
    }

    /// A 401 or 403 (not a rate limit) for a key that worked before: access was probably taken away. The hint, else nil.
    static func accessLost(status: Int, rateLimited: Bool, lastSuccess: Date?, host: String) -> String? {
        guard !rateLimited, status == 401 || status == 403, lastSuccess != nil else { return nil }
        return L("\(host) no longer lets this key in. Were you removed from the team? The data of this account was cleared from the phone.",
                 "\(host) lässt diesen Schlüssel nicht mehr herein. Wurdest du aus dem Team entfernt? Die Daten dieses Kontos wurden vom iPhone gelöscht.")
    }

    /// What to clear when access to <host> is lost: the cache keys that belong to it ("vercel:…", "render:…", "github:…").
    static func cacheKeysToClear(host: String, keys: [String]) -> [String] {
        let p = host.lowercased() + ":"
        return keys.filter { $0.lowercased().hasPrefix(p) }
    }
}
