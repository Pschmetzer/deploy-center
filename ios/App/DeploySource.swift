// Where a deploy came from (ideas 74 items 302, 303): the host's own word for it (Vercel `source`, Render `trigger`) as
// one kind, and which production deploys were started past Deploy Center (in the host dashboard, with another tool): a
// deploy that no push explains and no start from this app or a Mac matches. Pure logic (Foundation only, tested by
// ios/Tests/approvals-tests.swift). It reads, it starts nothing.

import Foundation

enum DeploySource: String, Equatable, CaseIterable {
    /// A push to the linked repository (the usual way).
    case git
    /// The host's command line tool (`vercel deploy`), from a laptop or a CI job.
    case cli
    /// The host's API or a deploy hook: a script, a CI job, Deploy Center itself.
    case api
    /// "Redeploy" in the host dashboard.
    case redeploy
    /// A new project imported or cloned in the dashboard.
    case importing
    /// A rollback or promote in the dashboard.
    case rollback
    /// A word this app does not know yet, or none.
    case unknown

    /// Vercel's deployment `source`: cli, git, import, import/repo, clone/repo, api-trigger-git-deploy, redeploy, v0-web …
    static func vercel(_ s: String?) -> DeploySource {
        guard let s = s?.lowercased(), !s.isEmpty else { return .unknown }
        switch s {
        case "git": return .git
        case "cli": return .cli
        case "redeploy": return .redeploy
        case "import", "import/repo", "clone/repo": return .importing
        case "promote", "rollback", "instant-rollback": return .rollback
        default: return s.hasPrefix("api") || s.hasSuffix("hook") ? .api : .unknown
        }
    }

    /// Render's deploy `trigger`: new_commit, manual, api, deploy_hook, blueprint_sync, rollback, deployed_by_render, other.
    static func render(_ s: String?) -> DeploySource {
        switch s?.lowercased() ?? "" {
        case "new_commit", "blueprint_sync": return .git
        case "manual": return .redeploy
        case "api", "deploy_hook": return .api
        case "rollback": return .rollback
        default: return .unknown
        }
    }

    /// Started by a person or a tool rather than by a push: the deploys worth matching against Deploy Center's own starts.
    var startedByHand: Bool { self != .git && self != .importing }

    var label: String {
        switch self {
        case .git: return L("Git push", "Git-Push")
        case .cli: return L("Command line", "Kommandozeile")
        case .api: return L("API or deploy hook", "API oder Deploy-Hook")
        case .redeploy: return L("Dashboard (redeploy)", "Dashboard (Redeploy)")
        case .importing: return L("Dashboard (import)", "Dashboard (Import)")
        case .rollback: return L("Dashboard (rollback)", "Dashboard (Rollback)")
        case .unknown: return L("Unknown", "Unbekannt")
        }
    }

    /// A production deploy as the host lists it.
    struct HostDeploy: Equatable {
        var id: String
        var project: String
        var at: Date
        var source: DeploySource
        var production = true
    }

    /// A start this app, a Mac (the journal) or the team journal knows about.
    struct Start: Equatable {
        var project: String
        var at: Date
    }

    /// The host may list a deploy a little before the start was written (the request is sent first) or a while after it
    /// (a queue): a start from 2 minutes after to 10 minutes before the deploy counts as its start.
    static let startBefore: TimeInterval = 10 * 60
    static let startAfter: TimeInterval = 2 * 60

    /// Item 302: the production deploys started by hand that no known start explains, oldest first. A push is never
    /// counted (that is the usual way, and the history shows it already); a project with no starts at all is still checked.
    static func shadow(_ deploys: [HostDeploy], starts: [Start]) -> [HostDeploy] {
        var used = Set<Int>()
        var out: [HostDeploy] = []
        for d in deploys.sorted(by: { $0.at < $1.at }) where d.production && d.source.startedByHand {
            // Each start explains one deploy: two redeploys after one click are one too many.
            if let i = starts.indices.first(where: { !used.contains($0) && starts[$0].project == d.project
                                                     && starts[$0].at >= d.at - startBefore && starts[$0].at <= d.at + startAfter }) {
                used.insert(i)
            } else {
                out.append(d)
            }
        }
        return out
    }

    /// The badge next to such a deploy in the history.
    static func shadowText(_ d: HostDeploy) -> String {
        L("Not started in Deploy Center: \(d.source.label)", "Nicht in Deploy Center gestartet: \(d.source.label)")
    }
}
