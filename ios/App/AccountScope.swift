// Deploy Center for iPhone — why an account sees less than expected (ideas 74 A11, A52, A53): which GitHub organization
// a token does not see for a repository, and what Vercel's and Render's refusals mean. Pure: ios/Tests checks it.

import Foundation

enum AccountScope {
    /// The owners of <repos> ("owner/name") that the token does not see: not the login itself and not in <orgs>.
    /// Sorted, each once. An empty answer means every repository's owner is visible.
    static func missingOrgs(repos: [String], login: String?, orgs: [String]) -> [String] {
        let seen = Set(orgs.map { $0.lowercased() } + [login?.lowercased()].compactMap { $0 })
        var out: [String] = [], have = Set<String>()
        for r in repos {
            guard let o = r.split(separator: "/").first.map(String.init), !o.isEmpty, !seen.contains(o.lowercased()),
                  have.insert(o.lowercased()).inserted else { continue }
            out.append(o)
        }
        return out.sorted { $0.lowercased() < $1.lowercased() }
    }

    static func missingText(_ owners: [String]) -> String? {
        guard !owners.isEmpty else { return nil }
        let list = owners.joined(separator: ", ")
        return L("The GitHub token does not see \(list): grant it access to the organization (or authorize it for SSO), or the pull requests stay empty.",
                 "Das GitHub-Token sieht \(list) nicht: Zugriff auf die Organisation geben (oder für SSO freischalten), sonst bleiben die Pull Requests leer.")
    }

    enum Cause: String, Equatable { case key, team, sso, role, suspended, workspace, unknown }

    /// What a refusal of Vercel means, from its error code (`error.code`) and the HTTP status.
    static func vercel(status: Int, code: String?) -> Cause {
        switch code?.lowercased() {
        case "sso_required", "saml_required": return .sso
        case "team_unauthorized", "team_not_found", "not_a_team_member": return .team
        case "forbidden": return status == 401 ? .key : .role
        case "invalid_token", "not_authorized", "unauthorized": return .key
        default: return status == 401 ? .key : status == 403 ? .role : .unknown
        }
    }

    /// What a refusal of Render means for one workspace: 401 is the key; 403 on one workspace while others answer is
    /// that workspace; "suspended" in the message is the service, not a right.
    static func render(status: Int, message: String?, otherWorkspacesAnswer: Bool) -> Cause {
        if let m = message?.lowercased(), m.contains("suspend") { return .suspended }
        if status == 401 { return .key }
        if status == 403 { return otherWorkspacesAnswer ? .workspace : .role }
        if status == 404 && otherWorkspacesAnswer { return .workspace }
        return .unknown
    }

    static func text(_ c: Cause, provider: String, account: String?) -> String {
        let a = account.map { " (\($0))" } ?? ""
        switch c {
        case .key: return L("\(provider)\(a): the key was refused. It may be expired or revoked; type a new one.",
                            "\(provider)\(a): der Schlüssel wurde abgelehnt. Er ist vielleicht abgelaufen oder widerrufen; neuen eintippen.")
        case .team: return L("\(provider)\(a): the key is not a member of this team, or the team id is wrong.",
                             "\(provider)\(a): der Schlüssel gehört nicht zu diesem Team, oder die Team-ID stimmt nicht.")
        case .sso: return L("\(provider)\(a): the team requires single sign-on. Sign in on the web once, then make a new key.",
                            "\(provider)\(a): das Team verlangt Single Sign-on. Einmal im Web anmelden, dann einen neuen Schlüssel erstellen.")
        case .role: return L("\(provider)\(a): your role does not allow this. Ask a team owner.",
                             "\(provider)\(a): deine Rolle erlaubt das nicht. Einen Team-Owner fragen.")
        case .suspended: return L("\(provider)\(a): the service is suspended, not a missing right. Resume it on the dashboard.",
                                  "\(provider)\(a): der Dienst ist pausiert (suspended), kein fehlendes Recht. Im Dashboard fortsetzen.")
        case .workspace: return L("\(provider)\(a): the key cannot read this workspace; other workspaces answer.",
                                  "\(provider)\(a): der Schlüssel kann diesen Workspace nicht lesen; andere Workspaces antworten.")
        case .unknown: return L("\(provider)\(a): the request was refused.", "\(provider)\(a): die Anfrage wurde abgelehnt.")
        }
    }
}
