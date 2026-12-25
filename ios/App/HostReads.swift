// Deploy Center for iPhone — Read-only questions about who can do what at the hosts: organisation settings, a
// repository's protection, keys and webhooks, a Vercel team's members and events. Nothing is changed. What the key may
// not read stays "not known"; a wider key is never asked for.

import Foundation

extension Vercel {
    /// The newest events of the account or team, as `ProviderAudit` words them.
    func events() async throws -> [ProviderAudit.Event] {
        let r = try await http.get(t("/v3/events?limit=50&withPayload=true"))
        return ProviderAudit.sorted(ProviderAudit.vercel((try? JSONSerialization.data(withJSONObject: r)) ?? Data()))
    }

    /// The team's members counted by role (no names are kept); nil for a personal account.
    func memberRoles() async throws -> [String: Int]? {
        guard let team else { return nil }
        let id = team.addingPercentEncoding(withAllowedCharacters: Vercel.idCharacters) ?? team
        let r = try await http.get("/v3/teams/\(id)/members?limit=100") as? JSON
        return ProviderAccess.countByRole(r?["members"] as? [JSON] ?? [])
    }
}

extension GitHub {
    /// A list answer, at most its first 100 rows; nil when the key may not read it.
    private static func list(_ answer: Any?) -> [JSON]? { answer as? [JSON] }

    func orgFacts(_ org: String) async -> OrgHygiene.Facts {
        let o = Self.pathPart(org)
        let settings = (try? await http.get("/orgs/\(o)")) as? JSON
        let owners = Self.list(try? await http.get("/orgs/\(o)/members?role=admin&per_page=100"))
        let members = Self.list(try? await http.get("/orgs/\(o)/members?per_page=100"))
        let without2FA = Self.list(try? await http.get("/orgs/\(o)/members?filter=2fa_disabled&per_page=100"))
        let outside = Self.list(try? await http.get("/orgs/\(o)/outside_collaborators?per_page=100"))
        return OrgHygiene.Facts(org: org,
                                twoFactorRequired: settings?["two_factor_requirement_enabled"] as? Bool,
                                basePermission: settings?["default_repository_permission"] as? String,
                                publicReposByMembers: settings?["members_can_create_public_repositories"] as? Bool,
                                owners: owners?.count, members: members?.count,
                                without2FA: without2FA?.count, outside: outside?.count)
    }

    /// The installed GitHub Apps of an organisation (only an owner can read them).
    func installedApps(_ org: String) async -> (all: Int, everyRepo: Int)? {
        let r = (try? await http.get("/orgs/\(Self.pathPart(org))/installations?per_page=100")) as? JSON
        return r.map { ProviderAccess.appCounts($0) }
    }

    /// The members' logins; nil when not readable or more than one page (then "outside" cannot be told).
    func memberLogins(_ org: String) async -> Set<String>? {
        let o = Self.pathPart(org)
        guard let list = Self.list(try? await http.get("/orgs/\(o)/members?per_page=100")), list.count < 100 else { return nil }
        return Set(list.compactMap { $0.str("login") })
    }

    /// Classic protection and rulesets of the branch production is built from (nil: the default branch).
    func protection(_ repo: String, branch: String?) async throws -> BranchProtection.Facts {
        let info = try await http.get("/repos/\(repo)") as? JSON
        let name = branch ?? info?.str("default_branch") ?? "main"
        let b = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) ?? name
        let state = try await http.get("/repos/\(repo)/branches/\(b)") as? JSON
        let protected = state?["protected"] as? Bool ?? false
        var rules: [String] = []
        do {
            let answer = try await http.get("/repos/\(repo)/rules/branches/\(b)")
            rules = (Self.list(answer) ?? []).compactMap { $0.str("type") }
        } catch let e as APIError where e.status == 404 || (e.status == 403 && !e.rateLimited) {
            // No rulesets on this plan: classic protection still answers.
        }
        var classic: BranchProtection.Facts.Classic?
        if protected, let c = (try? await http.get("/repos/\(repo)/branches/\(b)/protection")) as? JSON {
            func on(_ k: String) -> Bool { (c[k] as? JSON)?["enabled"] as? Bool ?? false }
            classic = .init(pullRequest: c["required_pull_request_reviews"] != nil, statusChecks: c["required_status_checks"] != nil,
                            forcePush: on("allow_force_pushes"), deletion: on("allow_deletions"))
        }
        let checks = (((state?["protection"] as? JSON)?["required_status_checks"] as? JSON)?["contexts"] as? [Any])?.count ?? 0
        return BranchProtection.Facts(repo: repo, defaultBranch: name, isPrivate: info?["private"] as? Bool ?? false,
                                      branchProtected: protected, branchChecks: checks, rules: rules, classic: classic)
    }

    func deployKeys(_ repo: String) async -> [ProviderAccess.DeployKey]? {
        let list = Self.list(try? await http.get("/repos/\(repo)/keys?per_page=100"))
        return list.map { ProviderAccess.deployKeys($0, now: Date()) }
    }

    /// Host names only: a webhook's address can carry a secret.
    func webhookHosts(_ repo: String) async -> [String]? {
        let list = Self.list(try? await http.get("/repos/\(repo)/hooks?per_page=100"))
        return list.map { ProviderAccess.webhookHosts($0) }
    }
}
