// Deploy Center for iPhone — Reads from GitHub who approved the commit that would go live, the way the CLI does
// (lib/team-approvals.sh team_approvals): the pull requests of the commit, their reviews, the deploy-approved-by:
// labels on them and on open issues that name the commit (added by that person, as the label's events say), and
// who may push. TeamRules counts what comes back (fromReviews, fromLabels, changesRequested, counted).
//
// Fail closed: no token, no network, GitHub's rate limit or an answer that cannot be read is `problem`, never "no
// approvals". Stricter than the CLI in one place: where the CLI reads a failed list of events or an approver's permission
// as empty, this reads it as "could not be checked".
//
// Only reads; GitHub is asked through `ApprovalSource`, so ios/Tests hands in made-up answers (never the network).
// Foundation only. The team file is read here too (`teamFile`), with "no file" and "could not read" kept apart.

import Foundation

/// One answer of GitHub, as the approval read needs it: the decoded JSON, an HTTP status that is not 2xx, or why there
/// was none.
enum GitHubAnswer {
    case ok(Any)
    case status(Int)
    case offline
    case rateLimited(Date?)
    case failed(String)
}

/// The GitHub calls of the approval read. `GitHub` (ClientGitHub.swift) asks api.github.com; tests answer themselves.
protocol ApprovalSource {
    var hasToken: Bool { get }
    /// GET /user: who the token belongs to.
    func login() async -> GitHubAnswer
    /// GET /user/teams (needs read:org), for the team file's roles.
    func userTeams() async -> GitHubAnswer
    /// GET /orgs/<org>/teams/<slug>/members (100 a page, page from 1; needs read:org)
    func teamMembers(org: String, slug: String, page: Int) async -> GitHubAnswer
    /// GET /repos/<r>/contents/<name>
    func contents(repo: String, name: String) async -> GitHubAnswer
    /// GET /repos/<r>: whether the repository can be read at all.
    func repository(repo: String) async -> GitHubAnswer
    /// GET /repos/<r>/commits/<sha>/pulls
    func commitPulls(repo: String, sha: String) async -> GitHubAnswer
    /// GET /repos/<r>/pulls/<n>/reviews (100 a page, page from 1)
    func reviews(repo: String, number: Int, page: Int) async -> GitHubAnswer
    /// GET /repos/<r>/issues?state=open (100 a page)
    func openIssues(repo: String, page: Int) async -> GitHubAnswer
    /// GET /repos/<r>/issues/<n>/events (100 a page)
    func events(repo: String, number: Int, page: Int) async -> GitHubAnswer
    /// GET /repos/<r>/commits/<sha>: the commit's time, for dismissStale.
    func commit(repo: String, sha: String) async -> GitHubAnswer
    /// GET /repos/<r>/collaborators/<login>/permission
    func permission(repo: String, login: String) async -> GitHubAnswer
    /// GET /orgs/<org>/members/<login>: 204 a member, 404 not (for membersOnly).
    func member(org: String, login: String) async -> GitHubAnswer
}

enum ApprovalFetch {
    /// Why the approvals could not be checked; each locks the deploy button (Approvals.Lock).
    enum Problem: Equatable {
        case noToken
        case offline
        case rateLimited(Date?)
        case unreadable(String)
        /// The commit that would go live is not known, so there is nothing to approve (it cannot be pinned).
        case noCommit
    }

    struct PullRef: Equatable {
        var number: Int
        var url: String?
    }

    struct Result: Equatable {
        /// The approvals that count: of people who may push, one each (not yet expired by approvalsValidHours).
        var have: [TeamRules.Approval] = []
        /// People who may push and whose newest review asks for changes.
        var changesRequested: [TeamRules.Approval] = []
        /// The pull requests of the commit, where a teammate can approve.
        var pulls: [PullRef] = []
        /// Their titles, for the ticket check (requireTicket).
        var titles: [String] = []
        var problem: Problem?

        var answer: TeamRules.ApprovalAnswer { problem.map { .unreadable(ApprovalFetch.why($0)) } ?? .found(have) }

        static func failed(_ p: Problem) -> Result { Result(problem: p) }
    }

    /// Pages read at most from one list (100 each): past that the read counts as not made.
    static let maxPages = 10

    /// For TeamRules' texts and the audit log (English, as lib/team.sh writes it).
    static func why(_ p: Problem) -> String {
        switch p {
        case .noToken: return "no GitHub token"
        case .offline: return "offline"
        case .rateLimited: return "GitHub's rate limit"
        case .unreadable(let s): return s
        case .noCommit: return "the commit to deploy is not known"
        }
    }

    static func problem(_ a: GitHubAnswer, _ what: String) -> Problem {
        switch a {
        case .offline: return .offline
        case .rateLimited(let at): return .rateLimited(at)
        case .failed(let s): return .unreadable("\(what): \(s.prefix(120))")
        case .status(let c): return .unreadable("\(what): HTTP \(c)")
        case .ok: return .unreadable("\(what): an answer that could not be read")
        }
    }

    // MARK: Parsing GitHub's answers (pure, tested on their own)

    static func str(_ o: [String: Any], _ path: String) -> String? {
        var cur: Any? = o
        for k in path.split(separator: ".") { cur = (cur as? [String: Any])?[String(k)] }
        return cur as? String
    }

    /// The login of GET /user; nil when it is not in the answer.
    static func login(_ any: Any) -> String? {
        guard let o = any as? [String: Any], let l = o["login"] as? String, !l.isEmpty else { return nil }
        return l
    }

    /// GET /repos/<r>/commits/<sha>/pulls: each pull request with its head and labels, and its title. nil: not a list.
    static func pulls(_ any: Any) -> [(pull: TeamRules.Pull, title: String)]? {
        guard let list = any as? [Any] else { return nil }
        var out: [(TeamRules.Pull, String)] = []
        for item in list {
            guard let o = item as? [String: Any], let n = o["number"] as? Int else { return nil }
            let labels = (o["labels"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["name"] as? String }
            out.append((TeamRules.Pull(number: n, url: o["html_url"] as? String, head: str(o, "head.sha"), labels: labels),
                        o["title"] as? String ?? ""))
        }
        return out
    }

    /// GET /repos/<r>/pulls/<n>/reviews. nil: not a list.
    static func reviews(_ any: Any) -> [TeamRules.Review]? {
        guard let list = any as? [Any] else { return nil }
        return list.compactMap { item in
            guard let o = item as? [String: Any], let login = str(o, "user.login"), let state = o["state"] as? String else { return nil }
            return TeamRules.Review(login: login, state: state, commitID: o["commit_id"] as? String, submittedAt: o["submitted_at"] as? String,
                                    url: o["html_url"] as? String, association: o["author_association"] as? String)
        }
    }

    /// GET /repos/<r>/issues?state=open: open issues and pull requests (GitHub lists both), as the CLI reads them; one
    /// that is also a pull request of the commit is counted once (TeamRules.fromLabels). nil: not a list.
    static func issues(_ any: Any) -> [TeamRules.Issue]? {
        guard let list = any as? [Any] else { return nil }
        return list.compactMap { item in
            guard let o = item as? [String: Any], let n = o["number"] as? Int else { return nil }
            let labels = (o["labels"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["name"] as? String }
            return TeamRules.Issue(number: n, url: o["html_url"] as? String, title: o["title"] as? String ?? "", body: o["body"] as? String ?? "", labels: labels)
        }
    }

    /// GET /repos/<r>/issues/<n>/events: the "labeled" events, in GitHub's order. nil: not a list.
    static func labelEvents(_ any: Any) -> [TeamRules.LabelEvent]? {
        guard let list = any as? [Any] else { return nil }
        return list.compactMap { item in
            guard let o = item as? [String: Any], o["event"] as? String == "labeled", let l = str(o, "label.name") else { return nil }
            return TeamRules.LabelEvent(label: l, actor: str(o, "actor.login") ?? "", createdAt: o["created_at"] as? String)
        }
    }

    /// GET /repos/<r>/collaborators/<login>/permission: admin, maintain or write may push (as team_can_write).
    static func mayPush(_ any: Any) -> Bool {
        guard let o = any as? [String: Any] else { return false }
        let role = (o["role_name"] as? String) ?? (o["permission"] as? String) ?? ""
        return ["admin", "maintain", "write"].contains(role)
    }

    /// deploy-center.json from GET /repos/<r>/contents/<name>; nil when the answer holds no base64 content.
    static func fileData(_ any: Any) -> Data? {
        guard let o = any as? [String: Any], o["encoding"] as? String == "base64", let b64 = o["content"] as? String else { return nil }
        return Data(base64Encoded: b64.replacingOccurrences(of: "\n", with: ""), options: .ignoreUnknownCharacters)
    }

    // MARK: Reading

    /// A list over pages of 100; nil (with the problem) when a page could not be read or there are more than maxPages.
    private static func pages<T>(_ what: String, _ ask: (Int) async -> GitHubAnswer, _ parse: (Any) -> [T]?) async -> ([T]?, Problem?) {
        var all: [T] = []
        for page in 1...maxPages {
            let a = await ask(page)
            guard case .ok(let any) = a else { return (nil, problem(a, what)) }
            guard let list = any as? [Any], let items = parse(any) else { return (nil, problem(.ok(any), what)) }
            all += items
            if list.count < 100 { return (all, nil) }
        }
        return (nil, .unreadable("\(what): more than \(maxPages * 100) entries"))
    }

    /// deploy-center.json (or .deploy-center.json) of <repo>: found, none (GitHub said 404 for all and the repository can
    /// be read), or not readable.
    /// With a project folder its file comes first, then the repo root's; a folder file that cannot be read fails closed.
    static func teamFile(_ s: ApprovalSource, repo: String, rootDirectory: String? = nil) async -> DeployGate.TeamRead {
        for name in TeamFileText.searchPaths(rootDirectory: rootDirectory) {
            let a = await s.contents(repo: repo, name: name)
            switch a {
            case .ok(let any):
                guard let d = fileData(any) else { return .unreadable("\(name): an answer that could not be read") }
                return .found(d)
            case .status(404): continue
            default: return .unreadable(why(problem(a, name)))
            }
        }
        // GitHub answers 404 for a private repository the token cannot see, too (as lib/team.sh): no proof of "no file".
        let a = await s.repository(repo: repo)
        if case .ok = a { return .none }
        return .unreadable(why(s.hasToken ? problem(a, "repository") : .noToken))
    }

    /// The login of the token; nil with the problem when it cannot be told.
    static func me(_ s: ApprovalSource) async -> (String?, Problem?) {
        guard s.hasToken else { return (nil, .noToken) }
        let a = await s.login()
        guard case .ok(let any) = a else { return (nil, problem(a, "user")) }
        guard let l = login(any) else { return (nil, .unreadable("user: no login in the answer")) }
        return (l, nil)
    }

    /// The token's teams as "@org/slug"; nil: not readable.
    static func teams(_ s: ApprovalSource) async -> [String]? {
        guard case .ok(let any) = await s.userTeams(), let list = any as? [[String: Any]] else { return nil }
        return Roles.teams(fromGitHub: list)
    }

    /// The logins (lowercased) of "@org/slug", child teams included; nil: not readable, so the caller stays closed.
    static func members(_ s: ApprovalSource, team: String) async -> [String]? {
        guard TeamRules.isTeamName(team) else { return nil }
        let parts = team.dropFirst().lowercased().split(separator: "/").map(String.init)
        var out: [String] = []
        for page in 1...10 {
            guard case .ok(let any) = await s.teamMembers(org: parts[0], slug: parts[1], page: page),
                  let list = any as? [[String: Any]] else { return nil }
            out += list.compactMap { ($0["login"] as? String)?.lowercased() }
            if list.count < 100 { return out }
        }
        return nil   // more than 1,000: not all of them known
    }

    /// Whether GitHub shows <sha> as verified; nil: not readable.
    static func verified(_ s: ApprovalSource, repo: String, sha: String) async -> Bool? {
        guard case .ok(let any) = await s.commit(repo: repo, sha: sha) else { return nil }
        return (((any as? [String: Any])?["commit"] as? [String: Any])?["verification"] as? [String: Any])?["verified"] as? Bool
    }

    /// Who approved <sha> of <repo>, counted as the CLI counts (only people who may push, one each), and who asks for
    /// changes. <me>: the login of this phone's token; its own reviews and labels never count.
    /// The titles of the pull requests of a commit, for the ticket check alone (empty when they cannot be read).
    static func pullTitles(_ s: ApprovalSource, repo: String, sha: String) async -> [String] {
        guard case .ok(let any) = await s.commitPulls(repo: repo, sha: sha), let found = pulls(any) else { return [] }
        return found.map(\.title).filter { !$0.isEmpty }
    }

    static func read(_ s: ApprovalSource, repo: String, sha: String?, me: String?, rules r: TeamRules.Rules) async -> Result {
        guard s.hasToken else { return .failed(.noToken) }
        guard let sha, !sha.isEmpty else { return .failed(.noCommit) }
        guard let me, !me.isEmpty else { return .failed(.unreadable("the GitHub login of the token is not known")) }
        let a = await s.commitPulls(repo: repo, sha: sha)
        guard case .ok(let any) = a else { return .failed(problem(a, "pull requests of the commit")) }
        guard let found = pulls(any) else { return .failed(problem(.ok(any), "pull requests of the commit")) }
        var prs = found.map(\.pull)
        var out = Result(pulls: prs.map { PullRef(number: $0.number, url: $0.url) }, titles: found.map(\.title).filter { !$0.isEmpty })
        for i in prs.indices {
            let n = prs[i].number
            let (list, p) = await pages("reviews of #\(n)", { await s.reviews(repo: repo, number: n, page: $0) }, reviews)
            guard let list else { out.problem = p; return out }
            prs[i].reviews = list
        }
        let (open, p) = await pages("open issues", { await s.openIssues(repo: repo, page: $0) }, issues)
        guard let open else { out.problem = p; return out }
        let named = TeamRules.naming(open, sha: sha)
        // The label events of every pull request and issue with a deploy-approved-by: label.
        var events: [Int: [TeamRules.LabelEvent]] = [:]
        let labelled = prs.filter { $0.labels.contains { $0.hasPrefix(TeamRules.labelPrefix) } }.map(\.number)
            + named.filter { $0.labels.contains { $0.hasPrefix(TeamRules.labelPrefix) } }.map(\.number)
        for n in Set(labelled).sorted() {
            let (list, p) = await pages("label events of #\(n)", { await s.events(repo: repo, number: n, page: $0) }, labelEvents)
            guard let list else { out.problem = p; return out }
            events[n] = list
        }
        // dismissStale: a label on a pull request counts only when added after its head commit, so its time is needed.
        if r.dismissStale {
            for i in prs.indices where labelled.contains(prs[i].number) {
                guard let head = prs[i].head, !head.isEmpty else { continue }
                let c = await s.commit(repo: repo, sha: head)
                switch c {
                case .ok(let any):
                    let o = any as? [String: Any] ?? [:]
                    prs[i].headDate = str(o, "commit.committer.date") ?? str(o, "commit.author.date")
                case .status:
                    // Its time is not known: the label does not count (as team_label_fresh), which refuses rather than allows.
                    prs[i].headDate = nil
                default: out.problem = problem(c, "head commit of #\(prs[i].number)"); return out
                }
            }
        }
        // membersOnly: a label counts only from a member of the repository's organization.
        var members: Set<String>? = nil
        if r.membersOnly {
            var m = Set<String>()
            let org = String(repo.split(separator: "/").first ?? "")
            let who = Set((prs.flatMap(\.labels) + named.flatMap(\.labels)).filter { $0.hasPrefix(TeamRules.labelPrefix) }
                .map { String($0.dropFirst(TeamRules.labelPrefix.count)) }.filter { !$0.isEmpty && !TeamRules.isBot($0) })
            for login in who.sorted() {
                let a = await s.member(org: org, login: login)
                switch a {
                case .ok: m.insert(login)
                case .status(302), .status(404): break
                default: out.problem = problem(a, "membership of \(login)"); return out
                }
            }
            members = m
        }
        let all = TeamRules.fromReviews(prs, me: me, dismissStale: r.dismissStale, membersOnly: r.membersOnly)
            + TeamRules.fromLabels(pulls: prs, issues: named, events: events, me: me, dismissStale: r.dismissStale,
                                   membersOnly: r.membersOnly, members: members)
        let blocked = TeamRules.changesRequested(prs, me: me)
        // Only people who may push count, and only they can block (team_can_write). 404: no rights.
        // A 403 is different: the token cannot inspect permissions, so a blocking review might be dropped; unreadable.
        var canPush = Set<String>()
        for login in Set((all + blocked).map(\.user)).sorted() {
            let a = await s.permission(repo: repo, login: login)
            switch a {
            case .ok(let any): if mayPush(any) { canPush.insert(login) }
            case .status(404): break
            default: out.problem = problem(a, "permission of \(login)"); return out
            }
        }
        out.have = TeamRules.counted(all, canPush: canPush)
        out.changesRequested = TeamRules.counted(blocked, canPush: canPush)
        return out
    }
}
