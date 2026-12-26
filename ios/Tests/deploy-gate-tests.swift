// The gate in front of a deploy from the phone (ios/App/DeployGate.swift) and its GitHub read (ApprovalFetch.swift),
// with a made-up GitHub (FakeGitHub below), never the network:
// - the cases of ios/Tests/fixtures/team/approval-cases.json (which tests/ios-rule-tests.sh runs through lib/team.sh with
//   a fake gh) go through ApprovalFetch.read as GitHub's answers, so the phone counts what the CLI counts;
// - fail closed: offline, rate limit, no token, an unreadable answer or no commit is "could not be checked";
// - the gate refuses with the reason for too few approvals, GitHub unreadable, changes requested, expired approvals and
//   approvalsFromGroups not met, lets a project with enough approvals through with its commit pinned, and follows
//   previewPolicy, rollbackPolicy and cancel as Policy says.
// Called from main.swift (ios/test.sh) and ios/Tests/team-rules.sh.

import Foundation

/// GitHub's answers by call; a call with no answer is a 404. `calls` lists every call made (all of them reads).
final class FakeGitHub: ApprovalSource, @unchecked Sendable {
    var hasToken = true
    var answers: [String: GitHubAnswer] = [:]
    var calls: [String] = []
    private let lock = NSLock()

    func reply(_ key: String) -> GitHubAnswer {
        lock.lock(); defer { lock.unlock() }
        calls.append(key)
        return answers[key] ?? .status(404)
    }
    func login() async -> GitHubAnswer { reply("user") }
    func userTeams() async -> GitHubAnswer { reply("teams") }
    func teamMembers(org: String, slug: String, page: Int) async -> GitHubAnswer { reply("members \(org)/\(slug) \(page)") }
    func contents(repo: String, name: String) async -> GitHubAnswer { reply("contents \(repo) \(name)") }
    func repository(repo: String) async -> GitHubAnswer { reply("repo \(repo)") }
    func commitPulls(repo: String, sha: String) async -> GitHubAnswer { reply("pulls \(repo) \(sha)") }
    func reviews(repo: String, number: Int, page: Int) async -> GitHubAnswer { reply("reviews \(repo) \(number) \(page)") }
    func openIssues(repo: String, page: Int) async -> GitHubAnswer { reply("issues \(repo) \(page)") }
    func events(repo: String, number: Int, page: Int) async -> GitHubAnswer { reply("events \(repo) \(number) \(page)") }
    func commit(repo: String, sha: String) async -> GitHubAnswer { reply("commit \(repo) \(sha)") }
    func permission(repo: String, login: String) async -> GitHubAnswer { reply("permission \(repo) \(login)") }
    func member(org: String, login: String) async -> GitHubAnswer { reply("member \(org) \(login)") }

    /// A team file as GitHub's contents API sends it.
    func teamFile(_ repo: String, _ json: String) {
        answers["contents \(repo) deploy-center.json"] = .ok(["encoding": "base64", "content": Data(json.utf8).base64EncodedString()])
    }
}

/// The result of an async piece of a test, handed back to the waiting thread.
final class WaitBox<T>: @unchecked Sendable { var value: T?; init() {} }

/// Runs an async piece of a test to its end (the tests themselves are synchronous).
func waitFor<T>(_ work: @escaping () async -> T) -> T {
    let box = WaitBox<T>(), done = DispatchSemaphore(value: 0)
    Task { box.value = await work(); done.signal() }
    done.wait()
    return box.value!
}

func runDeployGateTests(fixtures: String) {
    runApprovalFetchCaseTests(fixtures: fixtures)
    runApprovalFetchParseTests()
    runApprovalFetchFailTests()
    runDeployGateDecisionTests()
}

private func runApprovalFetchCaseTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("team/approval-cases.json")
    guard let data = try? Data(contentsOf: url), let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !cases.isEmpty else {
        check(false, "gate fetch: the approval fixture can be read"); return
    }
    let repo = "acme/shop"
    for c in cases {
        let name = c["case"] as? String ?? "?", me = c["me"] as? String ?? "", sha = c["sha"] as? String ?? ""
        let gh = FakeGitHub()
        let prs = c["prs"] as? [[String: Any]] ?? []
        gh.answers["pulls \(repo) \(sha)"] = .ok(prs as [Any])
        for p in prs {
            let n = (p["number"] as? NSNumber)?.intValue ?? 0
            gh.answers["reviews \(repo) \(n) 1"] = .ok((p["reviews"] as? [Any]) ?? [])
            if let head = (p["head"] as? [String: Any])?["sha"] as? String, let at = p["headDate"] as? String {
                gh.answers["commit \(repo) \(head)"] = .ok(["commit": ["committer": ["date": at]]])
            }
        }
        gh.answers["issues \(repo) 1"] = .ok((c["issues"] as? [Any]) ?? [])
        for (k, v) in c["events"] as? [String: Any] ?? [:] { gh.answers["events \(repo) \(k) 1"] = .ok((v as? [Any]) ?? []) }
        let writers = (c["writers"] as? [String]) ?? []
        var everyone = Set(writers)
        for p in prs { for r in p["reviews"] as? [[String: Any]] ?? [] { if let l = (r["user"] as? [String: Any])?["login"] as? String { everyone.insert(l) } } }
        for l in everyone { gh.answers["permission \(repo) \(l)"] = .ok(["role_name": writers.contains(l) ? "write" : "read"]) }
        for l in (c["orgMembers"] as? [String]) ?? [] { gh.answers["member acme \(l)"] = .ok([String: Any]()) }
        var r = TeamRules.Rules()
        r.dismissStale = (c["dismissStale"] as? Bool) ?? false
        r.membersOnly = (c["membersOnly"] as? Bool) ?? false
        let rules = r
        let got = waitFor { await ApprovalFetch.read(gh, repo: repo, sha: sha, me: me, rules: rules) }
        let now = ISO8601DateFormatter().date(from: c["now"] as? String ?? "") ?? Date()
        let e = TeamRules.expire(got.have, validHours: (c["validHours"] as? NSNumber)?.intValue, now: now)
        let have = e.have.map(\.user).sorted(), gone = e.expired.map(\.0.user).sorted()
        let want = ((c["want"] as? [String]) ?? []).sorted(), wantGone = ((c["expired"] as? [String]) ?? []).sorted()
        let blocked = got.changesRequested.map(\.user).sorted(), wantBlocked = ((c["changesRequested"] as? [String]) ?? []).sorted()
        let ok = got.problem == nil && have == want && gone == wantGone && blocked == wantBlocked
        check(ok, "gate fetch: \(name)\(ok ? "" : " (want \(want) \(wantGone) \(wantBlocked), have \(have) \(gone) \(blocked), \(String(describing: got.problem)))")")
    }
}

private func runApprovalFetchParseTests() {
    let pulls = ApprovalFetch.pulls([["number": 12, "html_url": "https://github.com/acme/shop/pull/12", "title": "Faster checkout (OPS-12)",
                                      "head": ["sha": "abc"], "labels": [["name": "deploy-approved-by:dev-two"], ["name": "bug"]]]] as [Any])
    check(pulls?.count == 1 && pulls?[0].pull.head == "abc" && pulls?[0].pull.labels == ["deploy-approved-by:dev-two", "bug"]
          && pulls?[0].title == "Faster checkout (OPS-12)", "gate parse: a pull request with head, labels and title")
    check(ApprovalFetch.pulls(["message": "Not Found"]) == nil, "gate parse: an object instead of the list is not \"no pull requests\"")
    check(ApprovalFetch.pulls([["title": "no number"]] as [Any]) == nil, "gate parse: a pull request without a number is not read")
    let rv = ApprovalFetch.reviews([["user": ["login": "dev-two"], "state": "APPROVED", "commit_id": "abc", "submitted_at": "2026-12-18T08:00:00Z",
                                     "author_association": "MEMBER"], ["state": "APPROVED"]] as [Any])
    check(rv == [TeamRules.Review(login: "dev-two", state: "APPROVED", commitID: "abc", submittedAt: "2026-12-18T08:00:00Z", url: nil, association: "MEMBER")],
          "gate parse: reviews, one without a user left out")
    let ev = ApprovalFetch.labelEvents([["event": "labeled", "label": ["name": "deploy-approved-by:dev-two"], "actor": ["login": "dev-two"], "created_at": "2026-12-18T09:00:00Z"],
                                        ["event": "commented", "actor": ["login": "dev-three"]]] as [Any])
    check(ev == [TeamRules.LabelEvent(label: "deploy-approved-by:dev-two", actor: "dev-two", createdAt: "2026-12-18T09:00:00Z")], "gate parse: only labeled events")
    check(ApprovalFetch.mayPush(["role_name": "maintain"]) && ApprovalFetch.mayPush(["permission": "admin"]) && !ApprovalFetch.mayPush(["role_name": "triage"])
          && !ApprovalFetch.mayPush(["permission": "read"]) && !ApprovalFetch.mayPush([String: Any]()), "gate parse: admin, maintain and write may push; triage and read not")
    check(ApprovalFetch.login(["login": "dev-one"]) == "dev-one" && ApprovalFetch.login(["login": ""]) == nil, "gate parse: the token's login")
    check(ApprovalFetch.fileData(["encoding": "base64", "content": "eyJhcHByb3ZhbHMiOiAxfQ==\n"]) == Data(#"{"approvals": 1}"#.utf8)
          && ApprovalFetch.fileData(["encoding": "none"]) == nil, "gate parse: the team file from the contents answer")
    let issues = ApprovalFetch.issues([["number": 3, "title": "Release 3f2a9c1e7b4d", "labels": [["name": "deploy-approved-by:dev-two"]]]] as [Any])
    check(issues?.first?.labels == ["deploy-approved-by:dev-two"] && issues?.first?.title == "Release 3f2a9c1e7b4d", "gate parse: open issues with labels")
}

private let sha = "3f2a9c1e7b4d5a6f8091a2b3c4d5e6f708192a3b"
private let repo = "acme/shop"

/// GitHub with PR #7 of <sha>: <reviews> as (login, state, hours before now), all writers but "dev-guest".
private func github(_ reviews: [(String, String, Double)], now: Date, file: String? = nil) -> FakeGitHub {
    let gh = FakeGitHub()
    gh.answers["user"] = .ok(["login": "dev-one"])
    gh.answers["repo \(repo)"] = .ok(["full_name": repo])
    if let file { gh.teamFile(repo, file) }
    gh.answers["pulls \(repo) \(sha)"] = .ok([["number": 7, "html_url": "https://github.com/acme/shop/pull/7", "title": "Checkout", "head": ["sha": sha], "labels": [Any]()]] as [Any])
    let f = ISO8601DateFormatter()
    gh.answers["reviews \(repo) 7 1"] = .ok(reviews.map { r -> Any in
        ["user": ["login": r.0], "state": r.1, "commit_id": sha, "submitted_at": f.string(from: now.addingTimeInterval(-r.2 * 3600))]
    })
    gh.answers["issues \(repo) 1"] = .ok([Any]())
    for l in ["dev-one", "dev-two", "dev-three", "ops-one", "ops-two"] { gh.answers["permission \(repo) \(l)"] = .ok(["role_name": "write"]) }
    gh.answers["permission \(repo) dev-guest"] = .ok(["role_name": "read"])
    return gh
}

private func runApprovalFetchFailTests() {
    let now = ISO8601DateFormatter().date(from: "2026-12-21T10:00:00Z")!
    let r = TeamRules.Rules()
    func read(_ gh: FakeGitHub, sha s: String? = sha, me: String? = "dev-one") -> ApprovalFetch.Result {
        let gh = gh
        return waitFor { await ApprovalFetch.read(gh, repo: repo, sha: s, me: me, rules: r) }
    }
    var gh = github([("dev-two", "APPROVED", 1)], now: now)
    check(read(gh).have.map(\.user) == ["dev-two"], "gate fetch: an approval by a writer counts")
    gh.answers["pulls \(repo) \(sha)"] = .offline
    var got = read(gh)
    check(got.problem == .offline && got.answer == .unreadable("offline"), "gate fetch: offline is not \"no approvals\"")
    gh = github([("dev-two", "APPROVED", 1)], now: now); gh.answers["reviews \(repo) 7 1"] = .rateLimited(now.addingTimeInterval(600))
    got = read(gh)
    check(got.problem == .rateLimited(now.addingTimeInterval(600)) && got.have.isEmpty, "gate fetch: the rate limit on the reviews")
    gh = github([("dev-two", "APPROVED", 1)], now: now); gh.answers["issues \(repo) 1"] = .ok(["message": "Bad credentials"])
    if case .unreadable? = read(gh).problem { check(true, "gate fetch: an answer that is no list cannot be counted") }
    else { check(false, "gate fetch: an answer that is no list cannot be counted") }
    gh = github([("dev-two", "APPROVED", 1)], now: now); gh.answers["permission \(repo) dev-two"] = .status(500)
    check(read(gh).problem == .unreadable("permission of dev-two: HTTP 500"), "gate fetch: a permission that cannot be read is not \"may not push\"")
    gh = github([("dev-two", "APPROVED", 1)], now: now); gh.answers["permission \(repo) dev-two"] = .status(404)
    got = read(gh)
    check(got.problem == nil && got.have.isEmpty, "gate fetch: 404 on the permission: no rights, no approval")
    gh = github([("dev-two", "APPROVED", 1)], now: now); gh.hasToken = false
    check(read(gh).problem == .noToken && gh.calls.isEmpty, "gate fetch: no token, no request")
    gh = github([("dev-two", "APPROVED", 1)], now: now)
    check(read(gh, sha: nil).problem == .noCommit && gh.calls.isEmpty, "gate fetch: no commit to pin, nothing approved")
    check(read(gh, me: nil).problem != nil, "gate fetch: without the token's login its own review could count, so it is not checked")
    gh = github([("dev-one", "APPROVED", 1), ("dev-guest", "APPROVED", 1)], now: now)
    check(read(gh).have.isEmpty, "gate fetch: the own review and one of someone who may not push do not count")
    // A full page of reviews asks for the next one, so a newer request for changes is not missed.
    gh = github([], now: now)
    gh.answers["reviews \(repo) 7 1"] = .ok((0..<100).map { _ in ["user": ["login": "dev-guest"], "state": "COMMENTED"] } as [Any])
    gh.answers["reviews \(repo) 7 2"] = .ok([["user": ["login": "dev-three"], "state": "CHANGES_REQUESTED", "commit_id": sha, "submitted_at": "2026-12-21T09:00:00Z"]] as [Any])
    check(read(gh).changesRequested.map(\.user) == ["dev-three"], "gate fetch: the second page of reviews is read")

    // The team file: found, none, not readable.
    func file(_ gh: FakeGitHub) -> DeployGate.TeamRead { waitFor { await ApprovalFetch.teamFile(gh, repo: repo) } }
    gh = FakeGitHub(); gh.teamFile(repo, #"{"approvals": 1}"#)
    check(file(gh) == .found(Data(#"{"approvals": 1}"#.utf8)), "gate team file: found")
    gh = FakeGitHub(); gh.answers["repo \(repo)"] = .ok(["full_name": repo])
    check(file(gh) == .none && gh.calls.count == 3, "gate team file: 404 for both names in a readable repository is none")
    gh = FakeGitHub()
    check(file(gh) == .unreadable("repository: HTTP 404"), "gate team file: a repository the token cannot see is not \"no file\"")
    gh = FakeGitHub(); gh.hasToken = false
    check(file(gh) == .unreadable("no GitHub token"), "gate team file: without a token a private repository is not \"no file\"")
    gh = FakeGitHub(); gh.answers["contents \(repo) deploy-center.json"] = .offline
    check(file(gh) == .unreadable("offline"), "gate team file: offline is not \"no file\"")
    gh = FakeGitHub(); gh.answers["contents \(repo) .deploy-center.json"] = .status(403)
    check(file(gh) == .unreadable("\(".deploy-center.json"): HTTP 403"), "gate team file: no rights is not \"no file\"")

    // A monorepo project: its folder's file first, then the root's.
    func inFolder(_ gh: FakeGitHub) -> DeployGate.TeamRead { waitFor { await ApprovalFetch.teamFile(gh, repo: repo, rootDirectory: "apps/web") } }
    let own = #"{"approvals": 2}"#
    gh = FakeGitHub(); gh.teamFile(repo, #"{"approvals": 1}"#)
    gh.answers["contents \(repo) apps/web/deploy-center.json"] = .ok(["encoding": "base64", "content": Data(own.utf8).base64EncodedString()])
    check(inFolder(gh) == .found(Data(own.utf8)), "gate team file: the project's folder wins")
    gh = FakeGitHub(); gh.teamFile(repo, #"{"approvals": 1}"#)
    check(inFolder(gh) == .found(Data(#"{"approvals": 1}"#.utf8)) && gh.calls.count == 3, "gate team file: without one in the folder, the root's")
    gh = FakeGitHub(); gh.teamFile(repo, #"{"approvals": 1}"#); gh.answers["contents \(repo) apps/web/deploy-center.json"] = .offline
    check(inFolder(gh) == .unreadable("offline"), "gate team file: an unreadable folder file does not fall back to the root")
}

private func runDeployGateDecisionTests() {
    let now = ISO8601DateFormatter().date(from: "2026-12-21T10:00:00Z")!   // a Monday
    func gate(_ gh: FakeGitHub, _ kind: Policy.Kind = .deploy, managed: ManagedConfig = ManagedConfig(), mac: DeploySnapshot.Team? = nil,
              sha s: String? = sha, count: Int = 1, feed: PhoneFeed? = nil, lastLive: Date? = nil) -> DeployGate.Outcome {
        var i = DeployGate.Input(kind: kind, project: "shop", sha: s, managed: managed)
        i.mac = mac; i.macKey = "Vercel/prj_shop"; i.feed = feed; i.count = count; i.lastLive = lastLive; i.now = now; i.local = TimeZone(identifier: "UTC")!
        let input = i
        return waitFor { await DeployGate.run(gh, teamRepo: repo, repo: repo, input: input) }
    }
    func entry(_ o: DeployGate.Outcome, _ kind: Policy.Kind = .deploy) -> String {
        DeployGate.auditEntry(o, kind: kind, project: "shop", platform: "Vercel", by: "dev-one", at: now)?.detail ?? ""
    }
    func writes(_ gh: FakeGitHub) -> Bool { gh.calls.allSatisfy { !$0.hasPrefix("POST") } }

    // Too few approvals: refused with the reason, the lock and an audit entry; only reads were made.
    var gh = github([], now: now, file: #"{"approvals": 1}"#)
    var o = gate(gh)
    check(DeployGate.awaitsApproval(o), "gate: missing approvals count for the badge")
    check(!o.allowed && o.decision.codes == ["approval.missing"] && o.lock == .needMore(have: 0, need: 1)
          && o.lines.first == Approvals.lockText(.needMore(have: 0, need: 1), now: now) && o.lines.joined().contains("PR #7"),
          "gate: too few approvals refuse with the reason (\(o.decision.codes), \(o.lines))")
    check(entry(o).hasPrefix("deploy refused: approval.missing; policy "), "gate: the refusal goes to the audit log with its code (\(entry(o)))")
    check(DeployGate.auditEntry(o, kind: .deploy, project: "shop", platform: "Vercel", by: "dev-one", at: now)?.sha == sha, "gate: the audit entry names the commit")
    check(writes(gh) && gh.calls.contains("user"), "gate: only reads, and the token's login is asked")
    check(DeployGate.message(o, name: "shop", kind: .deploy).hasPrefix("shop is not deployed. Nothing was started."), "gate: the message says nothing was started")

    // Enough approvals: allowed, the approved commit pinned, the approvals written to the audit log.
    gh = github([("dev-two", "APPROVED", 1)], now: now, file: #"{"approvals": 1}"#)
    o = gate(gh)
    check(o.allowed && o.sha == sha && o.have.map(\.user) == ["dev-two"] && o.lines.isEmpty && entry(o).isEmpty, "gate: enough approvals deploy, the commit pinned")
    let seen = DeployGate.approvalEntry(o, project: "shop", platform: "Vercel", by: "dev-one", at: now)
    check(seen?.event == .approvalSeen && seen?.sha == sha && (seen?.detail.contains("dev-two") ?? false), "gate: the approvals it went ahead with are logged")

    // GitHub not readable: fail closed, and which lock says why.
    gh = github([("dev-two", "APPROVED", 1)], now: now, file: #"{"approvals": 1}"#); gh.answers["pulls \(repo) \(sha)"] = .offline
    o = gate(gh)
    check(!o.allowed && o.decision.codes == ["approval.unreadable"] && o.lock == .offline, "gate: GitHub offline refuses (\(o.decision.codes))")
    gh = github([("dev-two", "APPROVED", 1)], now: now, file: #"{"approvals": 1}"#); gh.answers["reviews \(repo) 7 1"] = .rateLimited(nil)
    o = gate(gh)
    check(o.decision.codes == ["approval.unreadable"] && o.lock == .rateLimited(resetAt: nil), "gate: the rate limit refuses")
    gh = github([("dev-two", "APPROVED", 1)], now: now, file: #"{"approvals": 1}"#); gh.hasToken = false
    o = gate(gh)
    check(o.decision.codes == ["approval.unreadable"] && o.lock == .noToken, "gate: no GitHub token refuses")
    check(!DeployGate.awaitsApproval(o), "gate: approvals that cannot be read are not counted")
    gh = github([("dev-two", "APPROVED", 1)], now: now, file: #"{"approvals": 1}"#)
    o = gate(gh, sha: nil)
    check(o.decision.codes == ["approval.unreadable"] && o.lock == .unreadable, "gate: no commit to pin refuses")

    // Changes requested.
    gh = github([("dev-two", "APPROVED", 1), ("dev-three", "CHANGES_REQUESTED", 1)], now: now, file: #"{"approvals": 1, "blockOnChangesRequested": true}"#)
    o = gate(gh)
    check(!o.allowed && o.decision.codes == ["approval.blocked"] && o.lock == .changesRequested(by: ["dev-three"]), "gate: changes requested refuse")
    gh = github([("dev-two", "APPROVED", 1), ("dev-three", "CHANGES_REQUESTED", 1)], now: now, file: #"{"approvals": 1}"#)
    check(gate(gh).allowed, "gate: changes requested do not hold it back without blockOnChangesRequested")

    // Expired approvals.
    gh = github([("dev-two", "APPROVED", 30)], now: now, file: #"{"approvals": 1, "approvalsValidHours": 24}"#)
    o = gate(gh)
    check(!o.allowed && o.decision.codes == ["approval.missing"] && o.lines.contains { $0.contains("Expired (approvals count for 24 h): dev-two") },
          "gate: an expired approval does not count, and says so (\(o.lines))")
    gh = github([("dev-two", "APPROVED", 2)], now: now, file: #"{"approvals": 1, "approvalsValidHours": 24}"#)
    check(gate(gh).allowed, "gate: a fresh approval counts")

    // approvalsFromGroups.
    let groups = #"{"approvals": 1, "approvalsFromGroups": 2, "approverGroups": {"dev": ["dev-two", "dev-three"], "ops": ["ops-one"]}}"#
    gh = github([("dev-two", "APPROVED", 1), ("dev-three", "APPROVED", 1)], now: now, file: groups)
    o = gate(gh)
    check(!o.allowed && o.decision.codes == ["approval.groups"] && o.lines == ["Locked: approvals from 1 of 2 groups. Still open: ops."],
          "gate: approvals from one group of two refuse (\(o.decision.codes), \(o.lines))")
    gh = github([("dev-two", "APPROVED", 1)], now: now, file: groups)
    o = gate(gh)
    check(o.need == 2 && o.decision.codes == ["approval.missing"], "gate: approvalsFromGroups raises the need to the number of groups")
    gh = github([("dev-two", "APPROVED", 1), ("ops-one", "APPROVED", 1)], now: now, file: groups)
    check(gate(gh).allowed, "gate: one approval from each group goes ahead")

    // No team file: no team rules, no GitHub reads for approvals; the managed configuration's minimum still counts.
    gh = github([], now: now)
    o = gate(gh)
    check(o.allowed && o.need == 0 && !gh.calls.contains { $0.hasPrefix("pulls") }, "gate: no team file, no approvals read")
    var m = ManagedConfig(); m.requireApprovals = 1
    o = gate(github([], now: now), managed: m)
    check(o.decision.codes == ["approval.missing"], "gate: the managed requireApprovals counts without a team file")
    gh = github([], now: now, file: #"{"approvals": 0}"#)
    check(gate(gh).allowed && !gh.calls.contains { $0.hasPrefix("pulls") }, "gate: approvals 0 asks GitHub for none")

    // The Mac's freeze (`deploys freeze`), from its phone feed: deploys wait until the next change, rollbacks do not.
    var closed = PhoneFeed(format: PhoneFeed.format)
    closed.at = "2026-12-21T09:55:00Z"
    closed.freeze = .init(configured: true, closedNow: true, reason: "release week", changesAt: "2026-12-21T12:00:00Z", nextReason: nil)
    o = gate(github([], now: now), feed: closed)
    check(!o.allowed && o.decision.codes == ["freeze.active"] && o.lines.last?.contains("release week") == true,
          "gate: the Mac's freeze refuses a deploy and says why (\(o.decision.codes), \(o.lines))")
    check(gate(github([], now: now), .rollback, feed: closed).allowed, "gate: the Mac's freeze leaves a rollback free")
    closed.freeze?.changesAt = nil
    check(gate(github([], now: now), feed: closed).decision.codes == ["freeze.active"], "gate: closed without a next change stays closed")
    closed.freeze?.changesAt = "2026-12-21T09:59:00Z"
    check(gate(github([], now: now), feed: closed).allowed, "gate: after the freeze's end it deploys")

    // The team file cannot be read: fail closed for changes, cancel still goes.
    gh = github([], now: now); gh.answers["contents \(repo) deploy-center.json"] = .offline
    o = gate(gh)
    check(!o.allowed && o.decision.codes == ["check.failed"] && o.lines.last == "deploy-center.json could not be read (offline).",
          "gate: an unreadable team file refuses a deploy, and says so (\(o.lines))")
    o = gate(github([], now: now, file: #"{"approvals": "two"}"#))
    check(o.decision.codes == ["team.file"] && o.lines.first?.contains("approvals: must be a whole number") == true,
          "gate: a broken team file refuses and names the problem (\(o.decision.codes), \(o.lines))")
    check(gate(gh, .rollback).decision.codes == ["check.failed"], "gate: and a rollback")
    check(gate(gh, .cancel).allowed, "gate: a cancel still goes")
    // …unless the Mac's block is younger than an hour: then what it says counts (and GitHub, which the phone cannot read, refuses).
    let mac = DeploySnapshot.Team(at: now.addingTimeInterval(-600), approvals: ["Vercel/prj_shop": .init(have: 1, need: 1)])
    o = gate(gh, mac: mac)
    check(!o.allowed && o.need == 1, "gate: the Mac's fresh rules count while the phone cannot read the file (\(o.decision.codes))")
    let old = DeploySnapshot.Team(at: now.addingTimeInterval(-7200), approvals: ["Vercel/prj_shop": .init(have: 1, need: 0)])
    check(gate(gh, mac: old).decision.codes == ["check.failed"], "gate: the Mac's rules older than an hour do not count")

    // Rollbacks, previews, bulk and cancel follow Policy.
    gh = github([], now: now, file: #"{"approvals": 2}"#)
    check(gate(gh, .rollback).allowed && !gh.calls.contains { $0.hasPrefix("pulls") }, "gate: deploy approvals do not hold back a rollback")
    gh = github([], now: now, file: #"{"rollbackPolicy": {"allow": false}}"#)
    o = gate(gh, .rollback)
    check(o.decision.codes == ["rollback.off"] && entry(o, .rollback).hasPrefix("rollback refused: rollback.off"), "gate: rollbackPolicy allow false refuses a rollback")
    gh = github([], now: now, file: #"{"rollbackPolicy": {"approvals": 1}}"#)
    check(gate(gh, .rollback).decision.codes == ["approval.missing"], "gate: rollbackPolicy approvals hold a rollback back")
    gh = github([], now: now, file: #"{"previewPolicy": {"approvals": 1}}"#)
    check(gate(gh, .preview).decision.codes == ["approval.missing"] && gate(github([], now: now, file: #"{"approvals": 1}"#), .preview).allowed,
          "gate: previews follow previewPolicy, not the production approvals")
    gh = github([("dev-two", "APPROVED", 1)], now: now, file: #"{"approvals": 1, "bulkPolicy": {"approvals": 2, "max": 3}}"#)
    check(gate(gh, .bulk, count: 2).decision.codes == ["approval.missing"], "gate: bulkPolicy approvals count in a bulk deploy")
    check(gate(gh, .bulk, count: 4).decision.codes == ["bulk.max", "approval.missing"], "gate: bulkPolicy max")
    gh = github([], now: now, file: #"{"approvals": 3, "freeze": {"from": "2026-12-20", "to": "2026-12-22"}}"#)
    o = gate(gh, .cancel)
    check(o.allowed && !gh.calls.contains { $0.hasPrefix("pulls") }, "gate: cancel is never held back by a freeze or approvals")
    check(gate(gh).decision.codes == ["freeze.active", "approval.missing"], "gate: a freeze and the approvals both named")

    // Rules only a Mac checks refuse a production deploy on the iPhone; a quiet day is a freeze the iPhone keeps itself.
    gh = github([], now: now, file: #"{"requireStaging": true, "projects": {"shop": {"maxDeploysPerDay": 3}}}"#)
    o = gate(gh)
    check(o.decision.codes == ["phone.off"] && o.lines.first?.contains("requireStaging, maxDeploysPerDay") == true,
          "gate: rules the iPhone cannot check send the deploy to the Mac (\(o.decision.codes), \(o.lines))")
    check(gate(gh, .rollback).allowed, "gate: and leave the rollback alone")
    for file in [#"{"version": 2}"#, #"{"requireCodeOwner": true}"#,
                 #"{"cooldownMinutes": 10}"#, #"{"projects": {"shop": {"approvalComment": true}}}"#,
                 #"{"requireLabel": "client-approved"}"#, #"{"projects": {"shop": {"requirePreviewWhenRed": true}}}"#] {
        gh = github([], now: now, file: file)
        check(gate(gh).decision.codes == ["phone.off"], "gate: \(file) sends the deploy to the Mac")
    }
    gh = github([], now: now, file: #"{"cooldownMinutes": 10, "projects": {"shop": {"cooldownMinutes": 0}}}"#)
    check(gate(gh).allowed, "gate: a project may turn it off again (\(gate(gh).decision.codes))")
    gh = github([], now: now, file: #"{"version": 1, "escalation": ["@lead"], "sbomUrl": "https://shop.example/sbom", "bakeMinutes": 30, "quietDays": ["2026-12-24"]}"#)
    check(gate(gh).allowed, "gate: what refuses nothing stays allowed (\(gate(gh).decision.codes))")
    gh = github([], now: now, file: #"{"quietDays": ["2026-12-21"]}"#)
    check(gate(gh).decision.codes == ["freeze.active"], "gate: a quiet day is a freeze")

    // requireRollbackPlan: a production deploy needs a successful one in the history, young enough with a number.
    gh = github([], now: now, file: #"{"requireRollbackPlan": 30}"#)
    check(gate(gh).decision.codes == ["rollback.plan"] && gate(gh, lastLive: now.addingTimeInterval(-40 * 86400)).decision.codes == ["rollback.plan"],
          "gate: no deploy to roll back to (none, unreadable or too old) refuses")
    check(gate(gh, lastLive: now.addingTimeInterval(-86400)).allowed && gate(gh, .rollback).allowed, "gate: with a way back it goes; a rollback needs none")

    // phoneUsers, roles and requireSignedCommits. github() answers "user" with dev-one.
    func codes(_ file: String, _ kind: Policy.Kind = .deploy, teams: [String]? = [], verified: Bool? = nil) -> [String] {
        let gh = github([], now: now, file: file)
        if let teams { gh.answers["teams"] = .ok(teams.map { ["slug": $0, "organization": ["login": "acme"]] as [String: Any] }) }
        if let verified { gh.answers["commit \(repo) \(sha)"] = .ok(["commit": ["verification": ["verified": verified]]]) }
        return gate(gh, kind).decision.codes
    }
    check(codes(#"{"phoneUsers": ["dev-one"]}"#).isEmpty && codes(#"{"phoneUsers": ["dev-two"]}"#) == ["role.team"]
          && codes(#"{"phoneUsers": ["dev-two"]}"#, .rollback) == ["role.team"] && codes(#"{"phoneUsers": ["dev-two"]}"#, .cancel) == ["role.team"],
          "gate: phoneUsers limits who may change anything")
    check(codes(#"{"roles": {"@acme/release": "deployer"}}"#, teams: ["release"]).isEmpty
          && codes(#"{"roles": {"@acme/release": "deployer"}}"#, teams: ["all"]) == ["role.team"], "gate: team roles")
    check(codes(#"{"roles": {"dev-one": "deployer", "@acme/x": "viewer"}}"#, teams: nil).isEmpty
          && codes(#"{"roles": {"@acme/release": "deployer"}}"#, teams: nil) == ["role.team"], "gate: teams unreadable, only the login's own role counts")
    check(codes(#"{"roles": {"dev-one": "boss"}}"#).contains("team.file"), "gate: a role nobody knows is a broken file, not no rule")
    check(codes(#"{"requireSignedCommits": true}"#, verified: true).isEmpty && codes(#"{"requireSignedCommits": true}"#, verified: false) == ["commit.unsigned"]
          && codes(#"{"requireSignedCommits": true}"#) == ["commit.unsigned"], "gate: requireSignedCommits needs GitHub's yes")
    var broken = DeployGate.Input(kind: .cancel, project: "shop", sha: nil, managed: ManagedConfig())
    broken.team = .found(Data(#"{"phoneUsers": "dev-two"}"#.utf8))
    check(DeployGate.decide(broken).allowed, "gate: a broken file never holds back a build cancel")
    broken.service = true
    check(DeployGate.decide(broken).decision.codes == ["check.failed"], "gate: a broken phoneUsers lets no service action through")

    // Observers: the login matters, and without a token it cannot be told.
    gh = github([], now: now, file: #"{"observers": ["dev-one"]}"#)
    check(gate(gh).decision.codes == ["role.observer"], "gate: an observer may not deploy")
    gh.hasToken = false
    check(gate(gh).decision.codes == ["login.unknown"], "gate: observers listed and no token: refused")

    // The ticket: in the commit message or a pull request title.
    var i = DeployGate.Input(kind: .deploy, project: "shop", sha: sha)
    i.team = .found(Data(#"{"requireTicket": true}"#.utf8)); i.now = now
    check(DeployGate.decide(i).decision.codes == ["ticket.missing"], "gate: requireTicket without a ticket")
    i.message = "Fix checkout (OPS-12)"
    check(DeployGate.decide(i).allowed, "gate: the ticket in the commit message")
    i.message = ""; i.team = .found(Data(#"{"requireTicket": true, "approvals": 1}"#.utf8))
    i.approvals = ApprovalFetch.Result(have: [TeamRules.Approval(user: "dev-two", via: "review on PR #7", url: nil, at: nil)], titles: ["Checkout (OPS-7)"])
    check(DeployGate.decide(i).allowed, "gate: the ticket in the pull request's title")
}
