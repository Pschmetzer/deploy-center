// Deploy Center for iPhone — what the hosts say about access, as counts (IDEEN-74 H 596–602, 611–613, 615, 621–624):
// Vercel access groups per project, members per role (never a name), too many owners, deploy keys and their age,
// webhooks whose host is not on the team's list, installed GitHub Apps, unsigned commits and commits by people outside
// the organization in what waits to go live. Pure logic: the hosts' answers in, numbers and hints out; nothing here asks.

import Foundation

enum ProviderAccess {
    // MARK: Vercel access groups (596, 597)

    /// From /v1/access-groups and /v1/access-groups/<id>/projects: project id → the names of the groups that reach it.
    static func groupsByProject(groups: [[String: Any]], projects: [String: [[String: Any]]]) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for g in groups {
            guard let id = g["accessGroupId"] as? String, let name = g["name"] as? String else { continue }
            for p in projects[id] ?? [] {
                if let pid = p["projectId"] as? String { out[pid, default: []].append(name) }
            }
        }
        return out.mapValues { Array(Set($0)).sorted() }
    }

    // MARK: Members per role (599, 600, 602)

    /// Members of a team (Vercel /v2/teams/<id>/members, GitHub org members with role) → count per role, upper case.
    static func countByRole(_ members: [[String: Any]]) -> [String: Int] {
        var c: [String: Int] = [:]
        for m in members { c[((m["role"] as? String) ?? "MEMBER").uppercased(), default: 0] += 1 }
        return c
    }

    /// "2 owners, 5 members, 1 viewer": counts only, in a fixed order.
    static func countText(_ c: [String: Int]) -> String {
        let order = ["OWNER", "ADMIN", "MEMBER", "DEVELOPER", "BILLING", "VIEWER", "CONTRIBUTOR"]
        let keys = c.keys.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
        return keys.map { "\(c[$0] ?? 0) \($0.lowercased())" }.joined(separator: ", ")
    }

    /// More than three owners: everyone of them can delete the team, its projects and its domains.
    static func tooManyOwners(_ c: [String: Int], limit: Int = 3) -> String? {
        let n = c["OWNER"] ?? 0
        guard n > limit else { return nil }
        return L("\(n) owners: more than \(limit) is more people than needed who can delete everything.",
                 "\(n) Owner: mehr als \(limit) sind mehr Personen als nötig, die alles löschen können.")
    }

    // MARK: Deploy keys, webhooks, apps (611–613, 615)

    struct DeployKey: Equatable { var ageDays: Int; var readOnly: Bool }

    /// GitHub repos/<r>/keys → age in days and read-only; the titles (often a machine's name) are not kept.
    static func deployKeys(_ json: [[String: Any]], now: Date) -> [DeployKey] {
        let f = ISO8601DateFormatter()
        return json.compactMap { k in
            guard let s = k["created_at"] as? String, let d = f.date(from: s) else { return nil }
            return DeployKey(ageDays: max(0, Int(now.timeIntervalSince(d) / 86_400)), readOnly: (k["read_only"] as? Bool) ?? false)
        }
    }

    /// Deploy keys older than a year or able to write: worth a look.
    static func deployKeyHint(_ keys: [DeployKey]) -> String? {
        let old = keys.filter { $0.ageDays >= 365 }.count, write = keys.filter { !$0.readOnly }.count
        guard old + write > 0 else { return nil }
        return L("\(keys.count) deploy key(s): \(old) older than a year, \(write) can write.",
                 "\(keys.count) Deploy-Schlüssel: \(old) älter als ein Jahr, \(write) mit Schreibrecht.")
    }

    /// GitHub repos/<r>/hooks → the host names the hooks send to (no path, no secret).
    static func webhookHosts(_ json: [[String: Any]]) -> [String] {
        json.compactMap { ((($0["config"] as? [String: Any])?["url"] as? String).flatMap { URL(string: $0)?.host?.lowercased() }) }
    }

    /// The hosts not on "allowedWebhookHosts" (a host or a parent domain of it); nil list: nothing is flagged.
    static func foreignHosts(_ hosts: [String], allowed: [String]?) -> [String] {
        guard let allowed else { return [] }
        let ok = allowed.map { $0.lowercased() }
        return Array(Set(hosts.filter { h in !ok.contains { h == $0 || h.hasSuffix("." + $0) } })).sorted()
    }

    /// GitHub /orgs/<o>/installations → the number of apps that reach all repositories, and in all.
    static func appCounts(_ json: [String: Any]) -> (all: Int, everyRepo: Int) {
        let list = (json["installations"] as? [[String: Any]]) ?? []
        return (list.count, list.filter { ($0["repository_selection"] as? String) == "all" }.count)
    }

    // MARK: What waits to go live (621–624)

    /// GitHub compare/commits answers → how many commits are not verified (`commit.verification.verified`).
    static func unsignedCount(_ commits: [[String: Any]]) -> Int {
        commits.filter { c in
            (((c["commit"] as? [String: Any])?["verification"] as? [String: Any])?["verified"] as? Bool) != true
        }.count
    }

    /// The team file's "requireSignedCommits": the refusal when unsigned commits wait, else nil.
    static func signedRefusal(require: Bool, unsigned: Int, project: String) -> String? {
        guard require, unsigned > 0 else { return nil }
        return L("\(project): \(unsigned) commit(s) waiting are not signed, and deploy-center.json requires signed commits.",
                 "\(project): \(unsigned) wartende(r) Commit(s) sind nicht signiert, und deploy-center.json verlangt signierte Commits.")
    }

    /// Authors (GitHub logins of the commits) who are not members of the organization; nil members: not known.
    static func outsideAuthors(_ commits: [[String: Any]], members: Set<String>?) -> Int? {
        guard let members else { return nil }
        let m = Set(members.map { $0.lowercased() })
        let authors = Set(commits.compactMap { (($0["author"] as? [String: Any])?["login"] as? String)?.lowercased() })
        return authors.subtracting(m).filter { !$0.hasSuffix("[bot]") }.count
    }
}
