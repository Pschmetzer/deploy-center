// Deploy Center for iPhone — What is read from GitHub once more, right around the deploy question.

import Foundation

extension PhoneStore {
    /// The GitHub client for a project's repository; nil when it is not on GitHub, not allowed, or the limit is spent.
    private func preflightGitHub(_ p: PhoneProject) -> (api: GitHub, repo: String)? {
        guard !demo, !p.foreignRepo, let repo = p.repo, ManagedConfig.current.providerAllowed("github"),
              ManagedConfig.current.repoAllowed(repo), RateGate.until == nil else { return nil }
        return (GitHub(token: token(.github)), repo)
    }

    /// The list can be minutes old. Unread (offline, no access): the list's answer holds.
    func headMoved(_ p: PhoneProject) async -> Bool {
        guard let g = preflightGitHub(p), let branch = p.branch, let known = p.headSha,
              let head = await g.api.head(repo: g.repo, ref: branch), head != known else { return false }
        say(L("\(p.shownName) has a newer commit now. Nothing was started; check and deploy again.",
              "\(p.shownName) hat jetzt einen neueren Commit. Es wurde nichts gestartet; prüfe und deploye noch einmal."), error: true, project: p.key)
        Task { _ = await reload(); confirmDeployKey = p.key }
        return true
    }

    /// The checks of the commit that would go live; nil when there are none or they cannot be read.
    func headChecks(_ p: PhoneProject) async -> OpenPull.Checks? {
        guard let g = preflightGitHub(p), let sha = p.headSha else { return nil }
        return await g.api.checks(repo: g.repo, sha: sha)
    }
}
