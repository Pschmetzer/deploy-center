// Deploy Center for iPhone — GitHub's `X-GitHub-SSO` header (IDEEN-74 G 549–553): a token that is not yet authorized
// for an organization with SAML single sign-on gets a 403 with `required; url=<authorize page>`, and a list that left
// such organizations out carries `partial-results; organizations=<ids>`. Pure logic: the header in, what to show out.
// The authorize link is only kept when it is an https page on github.com (no phishing through a forged answer).

import Foundation

enum GitHubSSO: Equatable {
    /// The token must be authorized for an organization first; the page to do it (github.com only).
    case required(URL?)
    /// The answer is missing what belongs to these organizations (their numeric ids, as GitHub sends them).
    case partial(orgIds: [String])

    static func parse(_ header: String?) -> GitHubSSO? {
        guard let h = header?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty else { return nil }
        let parts = h.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let kind = parts.first?.lowercased() else { return nil }
        var fields: [String: String] = [:]
        for p in parts.dropFirst() {
            guard let eq = p.firstIndex(of: "=") else { continue }
            fields[p[..<eq].trimmingCharacters(in: .whitespaces).lowercased()] = p[p.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        }
        switch kind {
        case "required": return .required(fields["url"].flatMap(safeLink))
        case "partial-results":
            let ids = (fields["organizations"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
            return .partial(orgIds: ids)
        default: return nil
        }
    }

    /// Only https://github.com/… without a user, password or port: anything else is dropped (553).
    static func safeLink(_ s: String) -> URL? {
        guard let u = URL(string: s), u.scheme?.lowercased() == "https", u.host?.lowercased() == "github.com",
              u.user == nil, u.password == nil, u.port == nil else { return nil }
        return u
    }

    /// The text under the error or at the foot of the list.
    var text: String {
        switch self {
        case .required(let url):
            return url == nil
                ? L("Your organization uses single sign-on: authorize this token for it in GitHub's token settings.",
                    "Deine Organisation nutzt Single Sign-on: dieses Token in GitHubs Token-Einstellungen für sie freigeben.")
                : L("Your organization uses single sign-on: authorize this token for it (opens GitHub).",
                    "Deine Organisation nutzt Single Sign-on: dieses Token für sie freigeben (öffnet GitHub).")
        case .partial(let ids):
            let n = ids.count
            return n == 1
                ? L("1 organization is hidden: the token is not authorized for its single sign-on.",
                    "1 Organisation ist ausgeblendet: das Token ist für ihr Single Sign-on nicht freigegeben.")
                : L("\(n) organizations are hidden: the token is not authorized for their single sign-on.",
                    "\(n) Organisationen sind ausgeblendet: das Token ist für ihr Single Sign-on nicht freigegeben.")
        }
    }
}
