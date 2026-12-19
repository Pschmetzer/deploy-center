// Deploy Center for iPhone — Tickets named in a commit (IDEEN-74 P 1084-1088): Jira or Linear keys (OPS-123),
// ServiceNow changes (CHG0012345) and GitHub issues (#123). The ticket and change hosts come from the MDM only
// (`ticketBaseUrl`, `changeBaseUrl`): no tracker host is written into the app. Foundation only (tested on Linux).

import Foundation

enum TicketLinks {
    struct Ref: Equatable, Hashable {
        enum Kind: String { case ticket, change, issue }
        let kind: Kind
        let id: String
        /// Nil when no base address is set for this kind: the reference is still shown, as text.
        let url: URL?
    }

    /// At most this many references of one text.
    static let limit = 5
    /// Words that look like a ticket key but are not one (UTF-8, SHA-256, ISO-8601, CVE-2024 …).
    static let notKeys: Set<String> = ["UTF", "SHA", "ISO", "CVE", "RFC", "HTTP", "TLS", "SSL", "ES", "MD", "GPT", "X", "UTC", "GMT", "PR", "IPV"]

    /// A base address of the MDM: https, a host, no user or password, at most 300 characters. The id is appended to it
    /// ("https://example.atlassian.net/browse/" + "OPS-123").
    static func base(_ s: String?) -> URL? {
        guard let s, s.count <= 300, s.hasPrefix("https://"), !s.contains(where: { $0.isWhitespace }),
              let c = URLComponents(string: s), let h = c.host, h.contains("."), c.user == nil, c.password == nil else { return nil }
        return URL(string: s)
    }

    /// The references of a commit message, each once, in the order they appear.
    static func find(_ text: String, repo: String?, ticketBase: URL?, changeBase: URL?) -> [Ref] {
        var out: [Ref] = []
        func add(_ r: Ref) { if !out.contains(where: { $0.kind == r.kind && $0.id == r.id }) && out.count < limit { out.append(r) } }
        let ns = text as NSString
        let pattern = #"(?<![A-Za-z0-9/#-])(?:(CHG[0-9]{7})|([A-Z][A-Z0-9]{1,9}-[1-9][0-9]{0,6})|#([1-9][0-9]{0,6}))(?![A-Za-z0-9-])"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if m.range(at: 1).location != NSNotFound {
                let id = ns.substring(with: m.range(at: 1))
                add(Ref(kind: .change, id: id, url: join(changeBase, id)))
            } else if m.range(at: 2).location != NSNotFound {
                let id = ns.substring(with: m.range(at: 2))
                guard let prefix = id.split(separator: "-").first, !notKeys.contains(String(prefix)) else { continue }
                add(Ref(kind: .ticket, id: id, url: join(ticketBase, id)))
            } else if m.range(at: 3).location != NSNotFound {
                let n = ns.substring(with: m.range(at: 3))
                add(Ref(kind: .issue, id: "#" + n, url: issueURL(repo: repo, number: n)))
            }
        }
        return out
    }

    static func join(_ base: URL?, _ id: String) -> URL? {
        guard let base else { return nil }
        return URL(string: base.absoluteString + id)
    }

    /// A GitHub issue or pull request (GitHub sends one to the other): only for a repo written owner/name.
    static func issueURL(repo: String?, number: String) -> URL? {
        guard let repo, repo.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://github.com/\(repo)/issues/\(number)")
    }

    /// owner/name from a commit's GitHub address (https://github.com/owner/name/commit/sha).
    static func repo(fromCommitURL u: URL?) -> String? {
        guard let u, u.host == "github.com" else { return nil }
        let parts = u.path.split(separator: "/")
        return parts.count >= 2 ? "\(parts[0])/\(parts[1])" : nil
    }

    static func label(_ r: Ref) -> String {
        switch r.kind {
        case .ticket: return L("Open ticket \(r.id)", "Ticket \(r.id) öffnen")
        case .change: return L("Open change \(r.id)", "Change \(r.id) öffnen")
        case .issue: return L("Open issue \(r.id)", "Issue \(r.id) öffnen")
        }
    }
}
