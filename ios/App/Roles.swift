// Deploy Center for iPhone — roles from the directory (IDEEN-74 H 586–593, 630, 639, 642–645): what the team file
// (deploy-center.json) says about people, read the way `deploys identity` reads it (lib/x-identity.sh):
//
//   "identities":      {"dev-one": {"vercel": "devone", "renderDomain": "example.com", "displayName": "Dev One"}}
//   "roles":           {"@acme/release": "deployer", "@acme/all": "viewer", "dev-two": "admin"}
//   "phoneUsers":      ["dev-one"]                  only these logins deploy from a phone (others look)
//   "breakGlassTeams": ["@acme/oncall"]             only these teams (or an admin) may force past a rule
//   "requireSignedCommits": true                    a production deploy waits while unsigned commits wait
//   "allowedWebhookHosts": ["hooks.example.com"]    webhooks to other hosts are named in the repo check
//
// A role comes from the GitHub teams of the login (kept for an hour), maintained by the company's directory sync (SCIM)
// at GitHub: Deploy Center only reads. The highest role that matches counts; the MDM's `role` caps it from above. When
// the teams cannot be read (a token without read:org), the answer is "viewer" with the reason: fail closed.
// Foundation only, so ios/Tests checks it on any machine.

import Foundation

enum Roles {
    typealias Role = ManagedConfig.Role

    static func rank(_ r: Role) -> Int { r == .admin ? 2 : r == .deployer ? 1 : 0 }
    static func label(_ r: Role) -> String {
        switch r {
        case .viewer: return L("Viewer", "Beobachter")
        case .deployer: return L("Deployer", "Deployer")
        case .admin: return L("Admin", "Admin")
        }
    }

    struct Identity: Equatable {
        var github: String
        var vercel: String?
        var renderDomain: String?
        var displayName: String?
    }

    /// The people part of a team file.
    struct Directory: Equatable {
        var identities: [String: Identity] = [:]      // by GitHub login, lower case
        var roles: [String: Role] = [:]               // "@org/team" or a login, lower case
        var phoneUsers: [String]?
        var breakGlassTeams: [String] = []
        var requireSignedCommits = false
        var allowedWebhookHosts: [String]?
        var problems: [String] = []
        var isEmpty: Bool { identities.isEmpty && roles.isEmpty && phoneUsers == nil && breakGlassTeams.isEmpty }
    }

    static func isLogin(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 39 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } && !s.hasPrefix("-")
    }
    /// "@org/team-slug".
    static func isTeam(_ s: String) -> Bool {
        guard s.hasPrefix("@") else { return false }
        let p = s.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        return p.count == 2 && isLogin(String(p[0])) && !p[1].isEmpty && p[1].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    static func parse(_ data: Data) -> Directory {
        var d = Directory()
        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        guard let top = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] else { d.problems.append("not a JSON object"); return d }
        if let v = top["identities"] {
            if let o = v as? [String: Any] {
                for (login, value) in o {
                    guard isLogin(login), let e = value as? [String: Any] else { d.problems.append("identities.\(login): a GitHub login with an object"); continue }
                    let s: (String) -> String? = { k in (e[k] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(80)) } }
                    let extra = e.keys.filter { !["vercel", "renderDomain", "displayName"].contains($0) }
                    if !extra.isEmpty { d.problems.append("identities.\(login): unknown key \(extra.sorted().joined(separator: ", "))") }
                    d.identities[login.lowercased()] = Identity(github: login, vercel: s("vercel"), renderDomain: s("renderDomain")?.lowercased(), displayName: s("displayName"))
                }
            } else { d.problems.append("identities: must be an object") }
        }
        if let v = top["roles"] {
            if let o = v as? [String: Any] {
                for (who, value) in o {
                    guard isTeam(who) || isLogin(who) else { d.problems.append("roles.\(who): an @org/team or a login"); continue }
                    guard let s = value as? String, let r = Role(rawValue: s.lowercased()) else { d.problems.append("roles.\(who): viewer, deployer or admin"); continue }
                    d.roles[who.lowercased()] = r
                }
            } else { d.problems.append("roles: must be an object") }
        }
        if let v = top["phoneUsers"] {
            if let a = v as? [Any], a.allSatisfy({ ($0 as? String).map(isLogin) ?? false }) { d.phoneUsers = a.compactMap { ($0 as? String)?.lowercased() } }
            else { d.problems.append("phoneUsers: a list of GitHub logins") }
        }
        if let v = top["breakGlassTeams"] {
            if let a = v as? [Any], a.allSatisfy({ ($0 as? String).map(isTeam) ?? false }) { d.breakGlassTeams = a.compactMap { ($0 as? String)?.lowercased() } }
            else { d.problems.append("breakGlassTeams: a list of @org/team") }
        }
        if let v = top["requireSignedCommits"] {
            if let n = v as? NSNumber, String(cString: n.objCType) == "c" { d.requireSignedCommits = n.boolValue }
            else if !(v is NSNumber), let b = v as? Bool { d.requireSignedCommits = b }
            else { d.problems.append("requireSignedCommits: true or false") }
        }
        if let v = top["allowedWebhookHosts"] {
            if let a = v as? [Any], a.allSatisfy({ ($0 as? String).map { !$0.isEmpty && $0.contains(".") && !$0.contains("/") } ?? false }) {
                d.allowedWebhookHosts = a.compactMap { ($0 as? String)?.lowercased() }
            } else { d.problems.append("allowedWebhookHosts: a list of host names") }
        }
        d.problems.sort()
        return d
    }

    // MARK: Who is who (585, 587, 639)

    /// The GitHub login behind a Vercel user name (as Vercel shows who started a deploy); nil when not listed.
    static func github(forVercel name: String, in d: Directory) -> String? {
        d.identities.values.first { $0.vercel?.lowercased() == name.lowercased() }?.github
    }
    /// The name to show for a login: the team file's displayName, else the login.
    static func shown(_ login: String, in d: Directory) -> String { d.identities[login.lowercased()]?.displayName ?? login }

    // MARK: The role (589–592)

    struct Effective: Equatable {
        var role: Role
        var source: String?       // "@acme/release", a login, "MDM", or nil (no rule: deployer as before)
        var note: String?         // why it is lower than it could be
    }

    /// teams: the login's teams as "@org/slug" (nil: could not be read). Without a "roles" map everyone is a deployer,
    /// as before; with one, a login that matches nothing is a viewer.
    static func effective(login: String?, teams: Set<String>?, in d: Directory, mdm: Role?) -> Effective {
        var e: Effective
        if d.roles.isEmpty {
            e = Effective(role: .deployer, source: nil, note: nil)
        } else if let login {
            var best: (Role, String)?
            if let r = d.roles[login.lowercased()] { best = (r, login) }
            if let teams {
                for t in teams.map({ $0.lowercased() }).sorted() {
                    if let r = d.roles[t], best.map({ rank(r) > rank($0.0) }) ?? true { best = (r, t) }
                }
                e = Effective(role: best?.0 ?? .viewer, source: best?.1, note: best == nil ? L("None of your teams has a role in deploy-center.json.", "Keines deiner Teams hat eine Rolle in deploy-center.json.") : nil)
            } else {
                // Teams unknown: a role of the login itself still counts, a team role cannot be checked.
                e = Effective(role: best?.0 ?? .viewer, source: best?.1,
                              note: L("Your GitHub teams could not be read (the token needs read:org), so team roles do not count.",
                                      "Deine GitHub-Teams waren nicht lesbar (das Token braucht read:org), daher zählen Team-Rollen nicht."))
            }
        } else {
            e = Effective(role: .viewer, source: nil, note: L("This phone does not know its GitHub login: add a GitHub token.", "Dieses iPhone kennt seinen GitHub-Login nicht: GitHub-Token hinzufügen."))
        }
        if let m = mdm, rank(m) < rank(e.role) { e = Effective(role: m, source: "MDM", note: L("Your organization's device management limits this phone.", "Die Geräteverwaltung deiner Organisation begrenzt dieses iPhone.")) }
        return e
    }

    /// The text for "My role" per project: "Deployer (@acme/release)".
    static func text(_ e: Effective) -> String { label(e.role) + (e.source.map { " (\($0))" } ?? "") }

    /// The teams of a login, kept an hour (GitHub /user/teams costs a call per page).
    struct TeamCache: Codable, Equatable {
        var login: String
        var teams: [String]
        var fetched: Date
        static let ttl: TimeInterval = 3600
        func valid(for login: String, now: Date) -> Bool { self.login.lowercased() == login.lowercased() && now.timeIntervalSince(fetched) < Self.ttl && now >= fetched }
        func expires() -> Date { fetched.addingTimeInterval(Self.ttl) }
    }

    /// GitHub's /user/teams answer → "@org/slug".
    static func teams(fromGitHub json: [[String: Any]]) -> [String] {
        json.compactMap { t in
            guard let slug = t["slug"] as? String, let org = (t["organization"] as? [String: Any])?["login"] as? String else { return nil }
            return "@\(org)/\(slug)".lowercased()
        }.sorted()
    }

    // MARK: Phone users and break glass (630, 631, 642)

    /// With "phoneUsers", only those logins may change anything from a phone; everyone else looks.
    static func phoneAllowed(_ login: String?, in d: Directory) -> Bool {
        guard let list = d.phoneUsers else { return true }
        guard let l = login?.lowercased() else { return false }
        return list.contains(l)
    }

    /// Who may go past a rule on purpose (a freeze, missing approvals): an admin, or a member of a break-glass team.
    /// Without "breakGlassTeams" it is as before: whoever may deploy.
    static func mayBreakGlass(role: Role, teams: Set<String>?, in d: Directory) -> Bool {
        if role == .admin { return true }
        guard !d.breakGlassTeams.isEmpty else { return role == .deployer }
        guard let teams else { return false }
        return !Set(teams.map { $0.lowercased() }).isDisjoint(with: d.breakGlassTeams)
    }

    // MARK: The matrix (644, 645: docs/TEAM.md has the same table, scripts/check-roles.py compares)

    static let matrix: [(action: String, viewer: Bool, deployer: Bool, admin: Bool)] = [
        ("See projects, builds and logs", true, true, true),
        ("Deploy a preview", false, true, true),
        ("Deploy to production", false, true, true),
        ("Roll back", false, true, true),
        ("Cancel a build", false, true, true),
        ("Deploy in a freeze or without approvals (break glass)", false, false, true),
        ("Change the team file", false, false, true),
    ]

    static func allowed(_ action: String, _ r: Role) -> Bool {
        guard let row = matrix.first(where: { $0.action == action }) else { return false }
        return r == .admin ? row.admin : r == .deployer ? row.deployer : row.viewer
    }
}
