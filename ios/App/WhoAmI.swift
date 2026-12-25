// Deploy Center for iPhone — "Who am I where" (ideas 74 A): the login, the team and the role of each key, as the
// provider names them, one row per team, workspace or organization. Pure (Foundation only, tested by
// ios/Tests/accounts-tests.swift): AccountsView.swift asks the hosts and hands the answers in. Never a key or an e-mail.

import Foundation

enum WhoAmI {
    struct Row: Equatable, Identifiable {
        /// `label` is the host's name, `team` the team, workspace or organization by name (nil: the own account).
        var account: Account
        /// The team the app reads (Vercel: the chosen one).
        var inUse = false
        var id: String { account.id }
    }

    private static func row(_ provider: String, _ n: Int, host: String, login: String?, team: String?, role: String?, inUse: Bool = false) -> Row {
        Row(account: Account(provider: provider, id: "\(provider)-\(n)", label: host, team: team, login: login, role: role), inUse: inUse)
    }

    /// One row per team of the Vercel key with the role there; a key without a team is the personal account.
    static func vercel(login: String?, teams: [Vercel.TeamInfo], chosen: String?) -> [Row] {
        if teams.isEmpty { return [row("vercel", 0, host: "Vercel", login: login, team: nil, role: nil, inUse: true)] }
        return teams.enumerated().map { n, t in
            row("vercel", n, host: "Vercel", login: login, team: t.name, role: t.role, inUse: t.id == chosen)
        }
    }

    /// One row per Render workspace. Render's API names no role for the key.
    static func render(login: String?, owners: [Render.Owner]) -> [Row] {
        if owners.isEmpty { return [row("render", 0, host: "Render", login: login, team: nil, role: nil)] }
        return owners.enumerated().map { n, o in row("render", n, host: "Render", login: login, team: o.name, role: nil) }
    }

    /// The own GitHub account and one row per organization (`/user/memberships/orgs`), with the role there.
    static func github(login: String?, memberships: [[String: Any]]) -> [Row] {
        let orgs: [(String, String?)] = memberships.compactMap { m in
            guard let org = (m["organization"] as? [String: Any])?["login"] as? String, (m["state"] as? String ?? "active") == "active" else { return nil }
            return (org, m["role"] as? String)
        }.sorted { $0.0.lowercased() < $1.0.lowercased() }
        return [row("github", 0, host: "GitHub", login: login, team: nil, role: nil)]
            + orgs.enumerated().map { n, o in row("github", n + 1, host: "GitHub", login: login, team: o.0, role: o.1) }
    }

    /// The page as text for an admin (Accounts.whoAmI): masked names leave the team and number the hosts.
    static func text(_ rows: [Row], masked: Bool) -> String { Accounts.whoAmI(rows.map(\.account), masked: masked) }
}
