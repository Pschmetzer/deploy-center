// Checks of ios/App/Approvals.swift: which pull requests wait for me, the self-approval refusal and how long an approval
// still counts. Called from main.swift; ios/Tests/team-rules.sh runs them alone.

import Foundation

func runApprovalsTests() {
    typealias P = Approvals.PullRequest
    let prs = [
        P(repo: "acme/shop", number: 7, title: "Checkout", author: "dev-two", reviewers: ["Dev-One"], createdAt: "2026-11-09T10:00:00Z"),
        P(repo: "acme/shop", number: 8, title: "Own", author: "dev-one", reviewers: ["dev-one"], createdAt: "2026-11-08T10:00:00Z"),
        P(repo: "acme/shop", number: 9, title: "Draft", author: "dev-two", draft: true, reviewers: ["dev-one"], createdAt: "2026-11-07T10:00:00Z"),
        P(repo: "acme/api", number: 3, title: "Team", author: "dev-three", teams: ["Ops"], createdAt: "2026-11-06T10:00:00Z"),
        P(repo: "acme/api", number: 4, title: "Other team", author: "dev-three", teams: ["web"], createdAt: "2026-11-05T10:00:00Z"),
        P(repo: "acme/api", number: 5, title: "No time", author: "dev-three", reviewers: ["dev-one"]),
        P(repo: "acme/api", number: 6, title: "Both", author: "dev-four", reviewers: ["dev-one"], teams: ["ops"], createdAt: "2026-11-09T09:00:00Z"),
        P(repo: "acme/api", number: 10, title: "Other org", author: "dev-four", teams: ["other/ops"], createdAt: "2026-11-01T10:00:00Z"),
    ]
    let w = Approvals.waitingFor("dev-one", myTeams: ["acme/ops"], in: prs)
    check(w.map { "\($0.pull.repo)#\($0.pull.number)" } == ["acme/api#3", "acme/api#6", "acme/shop#7", "acme/api#5"],
          "approvals 174: waiting for me, oldest first, no draft, not my own, no other team (\(w.map(\.pull.number)))")
    check(w.first?.why == .team("acme/Ops"), "approvals 174: a team request names the team as GitHub wrote it")
    check(w.first(where: { $0.pull.number == 6 })?.why == .named, "approvals 174: asked by name wins over the team")
    check(Approvals.waitingFor("", myTeams: ["acme/ops"], in: prs).isEmpty, "approvals 174: no login, nothing waits")
    check(Approvals.waitingFor("dev-five", myTeams: [], in: prs).isEmpty, "approvals 174: not asked, nothing waits")

    check(Approvals.refusal(prs[1], login: "DEV-ONE") == .ownPull, "approvals 178: own pull request, case ignored")
    check(Approvals.refusal(prs[0], login: "dev-one") == nil, "approvals 178: someone else's may be approved")
    check(Approvals.refusal(prs[0], login: nil) == .loginUnknown, "approvals 178: no login, no approving")
    check(Approvals.refusal(prs[0], login: "  ") == .loginUnknown, "approvals 178: a blank login is no login")
    check(Approvals.refusal(prs[2], login: "dev-one") == .draft, "approvals 178: a draft is refused")
    check(Approvals.Refusal.ownPull.code == "approve.own" && !Approvals.Refusal.ownPull.text.isEmpty, "approvals 178: code and text")

    // 170: the status behind is:approved and is:needs-approval.
    check(Approvals.status(need: 0, have: 0) == .notNeeded && Approvals.status(need: 2, have: 1) == .needed(have: 1, need: 2)
          && Approvals.status(need: 1, have: 1) == .approved && Approvals.status(need: 1, have: 2, changesRequested: 1) == .blocked
          && Approvals.status(need: 1, have: 0, readable: false) == .unknown && Approvals.status(need: 0, have: 0, readable: false) == .notNeeded,
          "approvals 170: status from need, have, changes requested and readable")
    check(Approvals.matches("approved", .approved) && !Approvals.matches("approved", .blocked) && !Approvals.matches("approved", nil)
          && Approvals.matches("needs-approval", .blocked) && Approvals.matches("needs-approval", .needed(have: 0, need: 1))
          && !Approvals.matches("needs-approval", .unknown) && !Approvals.matches("needs-approval", .notNeeded), "approvals 170: which status each word finds")
    let now = ISO8601DateFormatter().date(from: "2026-11-09T12:00:00Z")!
    check(Approvals.remaining(at: "2026-11-09T07:00:00Z", validHours: 10, now: now) == 5 * 3600, "approvals 181: 5 h left")
    check(Approvals.remaining(at: "2026-11-09T07:00:00.123Z", validHours: 10, now: now) == 5 * 3600, "approvals 181: fractions of a second are read")
    check(Approvals.remaining(at: "2026-11-08T07:00:00Z", validHours: 10, now: now) == 0, "approvals 181: run out is 0")
    check(Approvals.remaining(at: nil, validHours: 10, now: now) == nil, "approvals 181: no time, counts without end")
    check(Approvals.remaining(at: "2026-11-09T07:00:00Z", validHours: nil, now: now) == nil, "approvals 181: no limit, counts without end")
    check(Approvals.remainingText(at: "2026-11-09T06:30:00Z", validHours: 10, now: now) == "Counts 4 h more", "approvals 181: hours rounded down")
    check(Approvals.remainingText(at: "2026-11-09T01:20:00Z", validHours: 11, now: now) == "Counts 20 min more", "approvals 181: minutes under an hour")
    check(Approvals.remainingText(at: "2026-11-09T01:00:10Z", validHours: 11, now: now) == "Counts 1 min more", "approvals 181: never 0 min while it counts")
    check(Approvals.remainingText(at: "2026-11-01T00:00:00Z", validHours: 1, now: now) == "Expired: ask again", "approvals 181: expired")
    check(Approvals.remainingText(at: nil, validHours: 1, now: now) == nil, "approvals 181: no line without a time")
}

/// Items 192 and 193: the shared ask text is the one integrations/notify/notify.sh --ask posts (integrations/tests/run.sh
/// checks the same fixture against it), and a text LogMask would change is not shared.
func runApprovalShareTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("team/ask-texts.json")
    guard let data = try? Data(contentsOf: url),
          let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !cases.isEmpty else {
        check(false, "approvals 192: the fixture can be read"); return
    }
    for c in cases {
        let name = c["case"] as? String ?? "?"
        guard let a = Approvals.Ask(json: c["ask"] as? [String: Any] ?? [:]) else { check(false, "approvals 192: \(name) reads"); continue }
        for (lang, german) in [("en", false), ("de", true)] {
            let got = Approvals.share(a, german: german)
            if let want = c[lang] as? String {
                check(got == .text(want, link: c["link"] as? String), "approvals 192 (\(lang)): \(name)\(got == .text(want, link: c["link"] as? String) ? "" : " (\(got))")")
            } else {
                check(got == .ready, "approvals 192 (\(lang)): \(name) (\(got))")
            }
        }
    }
    check(Approvals.Ask(json: ["need": 1]) == nil, "approvals 192: an answer without a project is no ask")
    // 193: a secret that reached a field (a branch named with a token, a repo URL with a password) is never shared.
    var leaky = Approvals.Ask(json: ["project": "web", "repo": "acme/shop", "branch": "ghp_abcdefghijklmnopqrstuvwxyz0123456789", "sha": "bbbb222bbbb222bbbb222bbbb222bbbb222bbbb", "by": "dev-one", "need": 1])!
    check(Approvals.share(leaky, german: false) == .refused, "approvals 193: a token in the text refuses the share")
    leaky.branch = "main"
    if case .text(let t, let l) = Approvals.share(leaky, german: false) {
        check(t.hasSuffix("\nApprove: https://github.com/acme/shop/commit/bbbb222bbbb222bbbb222bbbb222bbbb222bbbb") && l != nil, "approvals 193: the same ask without it is shared, the commit as its link")
    } else { check(false, "approvals 193: the same ask without it is shared") }
}

/// Items 202, 208, 212, 213, 240: the deploy button stays locked whenever approvals cannot be checked.
func runApprovalLockTests() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var c = Approvals.Check(need: 2, have: 2)
    check(Approvals.lock(c) == nil, "lock: enough approvals unlock")
    check(Approvals.lock(Approvals.Check(need: 0, hasToken: false, online: false)) == nil, "lock: no approvals needed, nothing to check")
    c.hasToken = false
    check(Approvals.lock(c) == .noToken, "lock 212: approvals asked for, no token: locked, not approved")
    c.hasToken = true; c.online = false
    check(Approvals.lock(c) == .offline, "lock 208: offline is locked even with approvals counted earlier")
    c.online = true; c.rateLimited = true; c.resetAt = now.addingTimeInterval(125)
    check(Approvals.lock(c) == .rateLimited(resetAt: now.addingTimeInterval(125)), "lock 240: the rate limit locks")
    check(Approvals.lockText(Approvals.lock(c)!, now: now) == "Locked, not approved: GitHub's rate limit. Try again in 3 min.", "lock 240: says when to try again")
    check(Approvals.lockText(.rateLimited(resetAt: now.addingTimeInterval(-5)), now: now).hasSuffix("Try again later."), "lock 240: a reset in the past says later")
    c.rateLimited = false; c.readable = false
    check(Approvals.lock(c) == .unreadable, "lock: an unreadable answer is locked")
    c.readable = true; c.changesRequestedBy = ["dev-two", "Admin-one", "dev-two", ""]
    check(Approvals.lock(c) == .changesRequested(by: ["Admin-one", "dev-two"]), "lock 202: changes requested lock, each name once")
    check(Approvals.lockText(Approvals.lock(c)!, now: now) == "Locked: changes requested by Admin-one, dev-two.", "lock 202: the hint names them")
    c.blockOnChangesRequested = false
    check(Approvals.lock(c) == nil, "lock 202: blockOnChangesRequested off lets enough approvals through")
    c.have = 1
    check(Approvals.lock(c) == .needMore(have: 1, need: 2) && Approvals.lockText(.needMore(have: 1, need: 2), now: now) == "Locked: 1 of 2 approvals.", "lock: too few approvals")
    // 240: what GitHub sends.
    check(Approvals.isRateLimited(status: 429, headers: [:]), "rate limit: 429")
    check(Approvals.isRateLimited(status: 403, headers: ["X-RateLimit-Remaining": "0"]), "rate limit: 403 with nothing left")
    check(Approvals.isRateLimited(status: 403, headers: ["Retry-After": "60"]), "rate limit: 403 with retry-after (secondary limit)")
    check(!Approvals.isRateLimited(status: 403, headers: ["x-ratelimit-remaining": "12"]), "rate limit: a plain 403 is a missing right, not a limit")
    check(!Approvals.isRateLimited(status: 200, headers: ["x-ratelimit-remaining": "0"]), "rate limit: an answer that came is no limit")
    check(Approvals.resetAt(headers: ["Retry-After": "60", "x-ratelimit-reset": "1"], now: now) == now.addingTimeInterval(60), "rate limit: retry-after wins")
    check(Approvals.resetAt(headers: ["X-RateLimit-Reset": "1800000300"], now: now) == now.addingTimeInterval(300), "rate limit: the reset time")
    check(Approvals.resetAt(headers: ["x-ratelimit-reset": "soon"], now: now) == nil, "rate limit: no time, no guess")
    // 213: the source of each approval.
    let a = TeamRules.Approval(user: "dev-one", via: "review on PR #12", url: nil, at: "2027-01-15T05:00:00.123Z")
    check(Approvals.sourceLine(a, now: Approvals.date("2027-01-15T08:00:30Z")!) == "dev-one · review on PR #12 · 3 h ago", "source 213: who, how, when")
    check(Approvals.sourceLine(TeamRules.Approval(user: "dev-two", via: "label on #7", url: nil, at: nil), now: now) == "dev-two · label on #7", "source 213: no time, no age")
    check(Approvals.via("something else") == "something else", "source 213: an unknown way stays as it is")
    check(Approvals.ago(30) == "just now" && Approvals.ago(150) == "2 min ago" && Approvals.ago(86400) == "1 day ago" && Approvals.ago(3 * 86400) == "3 days ago", "source 213: ages")
}

/// Items 302, 303: where a deploy came from, and the ones started past Deploy Center.
func runDeploySourceTests() {
    check(DeploySource.vercel("git") == .git && DeploySource.vercel("CLI") == .cli && DeploySource.vercel("redeploy") == .redeploy,
          "source 303: Vercel's words")
    check(DeploySource.vercel("import/repo") == .importing && DeploySource.vercel("clone/repo") == .importing, "source 303: an import")
    check(DeploySource.vercel("api-trigger-git-deploy") == .api && DeploySource.vercel("deploy-hook") == .api, "source 303: the API and a hook")
    check(DeploySource.vercel(nil) == .unknown && DeploySource.vercel("v0-web") == .unknown, "source 303: unknown stays unknown")
    check(DeploySource.render("new_commit") == .git && DeploySource.render("manual") == .redeploy && DeploySource.render("deploy_hook") == .api
          && DeploySource.render("rollback") == .rollback && DeploySource.render("other") == .unknown, "source 303: Render's triggers")
    check(!DeploySource.git.startedByHand && DeploySource.unknown.startedByHand && DeploySource.cli.startedByHand, "source 303: by hand")
    check(Set(DeploySource.allCases.map(\.label)).count == DeploySource.allCases.count, "source 303: a label each")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }
    let deploys = [
        DeploySource.HostDeploy(id: "d1", project: "shop", at: ago(3600), source: .api),        // started here 1 min before
        DeploySource.HostDeploy(id: "d2", project: "shop", at: ago(3000), source: .git),        // a push
        DeploySource.HostDeploy(id: "d3", project: "shop", at: ago(2400), source: .redeploy),   // dashboard, no start
        DeploySource.HostDeploy(id: "d4", project: "shop", at: ago(1200), source: .cli),        // a start 30 min before: too long ago
        DeploySource.HostDeploy(id: "d5", project: "blog", at: ago(600), source: .api, production: false),
        DeploySource.HostDeploy(id: "d6", project: "shop", at: ago(300), source: .api),         // the start came 1 min later
        DeploySource.HostDeploy(id: "d7", project: "shop", at: ago(250), source: .api),         // the same start cannot explain two
    ]
    let starts = [DeploySource.Start(project: "shop", at: ago(3660)), DeploySource.Start(project: "shop", at: ago(3100)),
                  DeploySource.Start(project: "shop", at: ago(240)), DeploySource.Start(project: "blog", at: ago(2400))]
    check(DeploySource.shadow(deploys, starts: starts).map(\.id) == ["d3", "d4", "d7"], "source 302: not started in Deploy Center")
    check(DeploySource.shadow([], starts: starts).isEmpty, "source 302: nothing to check")
    check(DeploySource.shadowText(deploys[2]) == "Not started in Deploy Center: Dashboard (redeploy)", "source 302: the badge")
}

/// Item 304: deploys outside the rule, the same cases as tests/x/audit-gaps.sh.
func runApprovalGapsTests() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }
    let need = ["shop": 1, "blog": 0]
    let deploys = [
        ApprovalGaps.Deploy(at: ago(7200), project: "shop", by: "dev-one", source: "mac"),
        ApprovalGaps.Deploy(at: ago(5400), project: "shop", by: "dev-one", source: "mac"),
        ApprovalGaps.Deploy(at: ago(3600), project: "shop", by: "dev-two", source: "mac"),
        ApprovalGaps.Deploy(at: ago(2400), project: "shop"),
        ApprovalGaps.Deploy(at: ago(1800), project: "blog"),
        ApprovalGaps.Deploy(at: ago(1200), project: "shop", production: false),
        ApprovalGaps.Deploy(at: ago(900), project: "shop", failed: true),
        ApprovalGaps.Deploy(at: ago(600), project: "admin"),
        ApprovalGaps.Deploy(at: ago(300), project: "shop"),
    ]
    let marks = [
        ApprovalGaps.Mark(at: ago(7260), project: "shop"),
        ApprovalGaps.Mark(at: ago(6600), project: "shop"),
        ApprovalGaps.Mark(at: ago(3720), project: "shop", forced: true, by: "dev-two", reason: "hotfix for the checkout"),
        ApprovalGaps.Mark(at: ago(60), project: "shop"),
        ApprovalGaps.Mark(at: ago(2400), project: "blog"),
    ]
    let r = ApprovalGaps.report(deploys: deploys, marks: marks, need: need)
    check(r.checked == 5, "gaps 304: five production deploys of shop checked")
    check(r.rows.map { $0.deploy.at } == [ago(5400), ago(3600), ago(2400)], "gaps 304: an approval 20 min before is too old, one 4 min after counts")
    check(r.gaps == 2 && r.forced == 1, "gaps 304: two gaps, one --force")
    check(r.rows[1].kind == .forced(by: "dev-two", reason: "hotfix for the checkout"), "gaps 304: the --force with who and why")
    check(r.rows.allSatisfy { $0.need == 1 }, "gaps 304: each row says how many were needed")
    check(ApprovalGaps.summary(r) == "2 of 5 without an approval, 1 with --force.", "gaps 304: the summary")
    let late = ApprovalGaps.report(deploys: deploys, marks: marks, need: need, from: ago(3000))
    check(late.checked == 2 && late.gaps == 1, "gaps 304: from limits the period")
    let none = ApprovalGaps.report(deploys: deploys, marks: marks, need: ["blog": 0])
    check(none.checked == 0 && ApprovalGaps.summary(none).hasPrefix("No production deploy"), "gaps 304: no project needs approvals")
    let all = ApprovalGaps.report(deploys: [deploys[0]], marks: marks, need: need)
    check(all.rows.isEmpty && ApprovalGaps.summary(all) == "All 1 production deploys had an approval.", "gaps 304: all approved")
    let both = ApprovalGaps.report(deploys: [ApprovalGaps.Deploy(at: ago(100), project: "shop")],
                                   marks: [ApprovalGaps.Mark(at: ago(200), project: "shop", forced: true), ApprovalGaps.Mark(at: ago(150), project: "shop")], need: need)
    check(both.rows.isEmpty, "gaps 304: an approval next to a --force: approved")
    check(!ApprovalGaps.hint.isEmpty, "gaps 304: a hint")
}

/// Items 197, 198, 229: approval figures, the same cases as tests/x/audit-approvals.sh.
func runApprovalStatsTests() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }
    let asked = [ApprovalStats.Asked(project: "shop", sha: "3f2a9c1", at: ago(7200)), ApprovalStats.Asked(project: "shop", sha: "3f2a9c1", at: ago(6000)),
                 ApprovalStats.Asked(project: "shop", sha: "9b1d2e4", at: ago(3000)), ApprovalStats.Asked(project: "blog", sha: "1111111", at: ago(1000))]
    let approved = [ApprovalStats.Approved(project: "shop", sha: "3f2a9c1d4e5b6a7", at: ago(5400), approvers: ["dev-two"]),
                    ApprovalStats.Approved(project: "shop", sha: "9b1d2e4aaaa", at: ago(2400), approvers: ["dev-two", "dev-three"]),
                    ApprovalStats.Approved(project: "shop", sha: "7c4e2a1", at: ago(1200), approvers: ["dev-three"]),
                    ApprovalStats.Approved(project: "blog", sha: "1111111", at: ago(400), approvers: ["dev-two"]),
                    ApprovalStats.Approved(project: "shop", sha: "0000000", at: ago(86400 * 100), approvers: ["dev-four"])]
    let r = ApprovalStats.report(asked: asked, approved: approved, from: ago(86400 * 90), to: now)
    check(r.rows.count == 4, "approval stats 197: four in 90 days")
    check(r.rows.map(\.waitMinutes) == [30, 10, nil, 10], "approval stats 197: from the first ask; none when nobody waited")
    check(r.projects == [ApprovalStats.Project(project: "blog", approvals: 1, measured: 1, medianWaitMinutes: 10, maxWaitMinutes: 10),
                         ApprovalStats.Project(project: "shop", approvals: 3, measured: 2, medianWaitMinutes: 20, maxWaitMinutes: 30)],
          "approval stats 197: per project, as the CLI")
    check(r.people == [ApprovalStats.Person(name: "Approver 1", count: 3), ApprovalStats.Person(name: "Approver 2", count: 2)], "approval stats 198: numbered")
    check(!ApprovalStats.csv(r).contains("dev-"), "approval stats 198: no login in the CSV without names")
    let n = ApprovalStats.report(asked: asked, approved: approved, from: ago(86400 * 90), to: now, names: true)
    check(n.people.map(\.name) == ["dev-two", "dev-three"], "approval stats 198: names on request")
    check(ApprovalStats.line(r.projects[1]) == "shop: 3 approved, median wait 20 min, longest 30 min", "approval stats 197: the line")
    check(ApprovalStats.line(ApprovalStats.Project(project: "x", approvals: 1, measured: 0, medianWaitMinutes: nil, maxWaitMinutes: nil)) == "x: 1 approved, no wait measured",
          "approval stats 197: nothing measured")
    let c = ApprovalStats.csv(n).split(separator: "\n")
    check(c.first == "at,project,sha,by,need,approvers,wait_minutes" && c.count == 5, "approval stats 229: the CLI's columns, a row each")
    check(c[2].contains("\"9b1d2e4aaaa\"") && c[2].contains("\"dev-two dev-three\",\"10\""), "approval stats 229: a row")
    check(ApprovalStats.median([]) == nil && ApprovalStats.median([1, 2, 3, 10]) == 2.5, "approval stats: median")
}
