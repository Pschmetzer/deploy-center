// Checks of ios/App/ApprovalRules.swift (ideas 74 items 166, 171, 185, 186, 200, 201, 211, 215, 233, 235, 239, 248):
// the same cases as tests/team-tests.sh where the CLI has them, read from the same fixtures (tests/fixtures/team).
// Made-up names only.

import Foundation

func runApprovalRulesTests(fixtures: String) {
    let team = URL(fileURLWithPath: fixtures).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("tests/fixtures/team")
    func api(_ name: String) -> Data { (try? Data(contentsOf: team.appendingPathComponent("api/\(name).json"))) ?? Data() }
    func pull(_ n: Int, head: String? = nil) -> TeamRules.Pull {
        TeamRules.Pull(number: n, head: head, reviews: TeamRules.reviews(fromGitHub: api("repos_acme_shop_pulls_\(n)_reviews")))
    }

    // 166: the CLI's fixtures, the CLI's counts (tests/fixtures/team/README.md). dev-one deploys.
    check(!TeamRules.reviews(fromGitHub: api("repos_acme_shop_pulls_12_reviews")).isEmpty, "rules: GitHub's reviews are read")
    check(TeamRules.fromReviews([pull(12)], me: "dev-one").map(\.user) == ["dev-two"], "rules: aaaa111 (#12) counts dev-two, as the CLI")
    check(TeamRules.fromReviews([pull(13)], me: "dev-one").isEmpty, "rules: bbbb222 (#13) counts none: own approval, then changes asked")
    let p30 = TeamRules.fromReviews([pull(30, head: "abab777abab777abab777abab777abab777abab")], me: "dev-one", membersOnly: true)
    check(p30.map(\.user) == ["dev-two"], "rules: abab777 (#30) counts dev-two: bots and a contributor do not")
    check(TeamRules.reviews(fromGitHub: Data("{}".utf8)).isEmpty, "rules: no list, no reviews")

    // 211, 235: the keys, read as lib/teampolicy.sh validates them.
    let file = Data(#"{"hotfixApprovals":1,"requireCodeOwner":true,"projects":{"api":{"production":true,"hotfixApprovals":0}}}"#.utf8)
    let top = TeamPolicy.readExtras(file, project: "shop"), api_ = TeamPolicy.readExtras(file, project: "api")
    check(top.hotfixApprovals == 1 && top.requireCodeOwner && !top.production && top.problems.isEmpty, "rules: the top level is read")
    check(api_.production && api_.hotfixApprovals == 0, "rules: a project's entry wins (production for a Render service)")
    let bad = TeamPolicy.readExtras(Data(#"{"hotfixApprovals":11,"requireCodeOwner":"yes","production":1}"#.utf8), project: nil)
    check(bad.problems.count == 3 && bad.hotfixApprovals == nil, "rules: wrong values are problems, as in the CLI")
    check(Set(TeamPolicy.extraKeys).isSubset(of: Set(schemaKeys(team))), "rules: the keys are in docs/deploy-center.schema.json")

    // 235: only fewer, only with the label, unreadable labels change nothing.
    check(TeamPolicy.hotfixNeed(top, need: 2, labels: ["Hotfix"]) == (1, true), "rules: a hotfix needs hotfixApprovals")
    check(TeamPolicy.hotfixNeed(top, need: 2, labels: ["EMERGENCY", "x"]).hotfix, "rules: emergency counts too, any case")
    check(TeamPolicy.hotfixNeed(top, need: 2, labels: ["bug"]) == (2, false), "rules: no label, no exception")
    check(TeamPolicy.hotfixNeed(top, need: 2, labels: nil) == (2, false), "rules: labels not readable: the rule stays")
    check(TeamPolicy.hotfixNeed(top, need: 1, labels: ["hotfix"]) == (1, false), "rules: never more than the rule (1 is not fewer than 1)")
    var three = top; three.hotfixApprovals = 3
    check(TeamPolicy.hotfixNeed(three, need: 2, labels: ["hotfix"]).need == 2, "rules: hotfixApprovals never raises")

    // 185, 186: CODEOWNERS as the CLI reads it (the fixture: *.md @acme/writers, /deploy-center.json @acme/admins).
    let co = (try? String(contentsOf: team.appendingPathComponent("files/acme/shop/.github/CODEOWNERS"), encoding: .utf8)) ?? ""
    check(!TeamPolicy.codeOwners(co).isEmpty, "owners: the fixture CODEOWNERS is read")
    check(TeamPolicy.owners(of: "README.md", TeamPolicy.codeOwners(co)) == ["acme/writers"], "owners: *.md matches at any depth")
    let lines = TeamPolicy.codeOwners("# all\n*       @lead\ndocs/   @Writer # docs\n/app/*.swift @dev-one @acme/ios\nbuild.log\n")
    check(lines.count == 4 && lines[1].owners == ["writer"], "owners: comments go, @ goes, lower case")
    check(TeamPolicy.owners(of: "docs/a/b.md", lines) == ["writer"], "owners: the last matching line wins")
    check(TeamPolicy.owners(of: "app/Main.swift", lines) == ["dev-one", "acme/ios"], "owners: an anchored pattern")
    check(TeamPolicy.owners(of: "app/sub/Main.swift", lines) == ["lead"], "owners: * does not cross a folder")
    check(TeamPolicy.owners(of: "build.log", lines).isEmpty, "owners: a line without owners takes ownership away")
    let flat = TeamPolicy.codeOwners("docs/* @dev-flat\nlib/ @dev-deep\n")
    check(TeamPolicy.owners(of: "docs/a.md", flat) == ["dev-flat"] && TeamPolicy.owners(of: "docs/a/b.md", flat).isEmpty
          && TeamPolicy.owners(of: "lib/x/y.sh", flat) == ["dev-deep"], "owners: docs/* is not recursive, lib/ is (as the CLI)")
    let teams = ["acme/writers": ["dev-two"]]
    let c1 = TeamPolicy.codeOwnerCheck(approvers: ["dev-two", "dev-three"], paths: ["README.md"], codeOwners: co, teams: teams)
    check(c1.owners == ["dev-two"] && c1.notOwner == ["dev-three"], "owners: a team member owns, another approver does not")
    check(TeamPolicy.notOwnerLine(c1) == "Not an owner of a changed path (requireCodeOwner): dev-three.", "owners: the refusal line as the CLI")
    check(TeamPolicy.codeOwnerCheck(approvers: ["dev-two"], paths: ["README.md"], codeOwners: co, teams: [:]).owners.isEmpty,
          "owners: a team not read does not count (fail closed)")
    check(TeamPolicy.codeOwnerCheck(approvers: ["dev-two"], paths: ["README.md"], codeOwners: nil, teams: teams).notOwner == ["dev-two"],
          "owners: no CODEOWNERS: no approval counts")
    check(TeamPolicy.codeOwnerCheck(approvers: ["dev-two"], paths: nil, codeOwners: co, teams: teams).owners.isEmpty,
          "owners: changed paths not readable: no approval counts")

    // 201: escalation after 8 h, owners not asked yet, people first.
    let asked = Date(timeIntervalSince1970: 1_800_000_000)
    check(TeamPolicy.escalation(askedAt: asked, now: asked.addingTimeInterval(7 * 3600), paths: ["app/A.swift"], codeOwners:
          "/app/ @acme/ios @dev-four", asked: [], author: "dev-one").isEmpty, "escalate: not before 8 h")
    check(TeamPolicy.escalation(askedAt: asked, now: asked.addingTimeInterval(8 * 3600), paths: ["app/A.swift"], codeOwners:
          "/app/ @acme/ios @dev-four @dev-one @dev-two", asked: ["dev-two"], author: "dev-one") == ["dev-four", "acme/ios"],
          "escalate: owners not asked, not the author, people first")

    // 171: ready once, not before, not again.
    check(Approvals.becameReady(before: (1, 2), now: (2, 2)), "ready: 1/2 → 2/2 says so")
    check(!Approvals.becameReady(before: (2, 2), now: (2, 2)), "ready: not again")
    check(!Approvals.becameReady(before: nil, now: (2, 2)), "ready: not on the first read")
    check(!Approvals.becameReady(before: (0, 0), now: (0, 0)), "ready: nothing needed, nothing to say")

    // 200: the reminder after 4 h, out of quiet hours.
    let utc = TimeZone(identifier: "UTC")!
    let at10 = ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z")!, at20 = ISO8601DateFormatter().date(from: "2026-12-01T20:00:00Z")!
    check(Approvals.reminder(askedAt: at10, answered: false, now: at10, zone: utc) == at10.addingTimeInterval(4 * 3600), "remind: 4 h after the ask")
    check(Approvals.reminder(askedAt: at10, answered: true, now: at10, zone: utc) == nil, "remind: not once answered")
    check(Approvals.reminder(askedAt: at20, answered: false, now: at20, quiet: (22, 7), zone: utc) == ISO8601DateFormatter().date(from: "2026-12-02T07:00:00Z"),
          "remind: quiet hours move it to their end")
    check(Approvals.reminder(askedAt: at10, answered: false, now: at10.addingTimeInterval(3 * 86400), zone: utc) == nil, "remind: no stale reminder")

    // 215: a group goes only whole.
    let g = Approvals.group([.init(project: "web", allowed: true, why: ""), .init(project: "api", allowed: false, why: "1 approval missing")])
    check(!g.ready && g.blocked.map(\.project) == ["api"] && g.free == ["web"], "group: the blocked first, nothing half")
    check(Approvals.group([.init(project: "web", allowed: true, why: "")]).ready, "group: all allowed: ready")
    check(!Approvals.group([]).ready, "group: no member, not ready")

    // 233: the preview of exactly the approved commit.
    let d0 = Date(timeIntervalSince1970: 0)
    let previews: [Approvals.Preview] = [
        .init(id: "p1", sha: "abab777abab777abab777abab777abab777abab", state: "READY", target: nil, createdAt: d0),
        .init(id: "p2", sha: "abab777abab777abab777abab777abab777abab", state: "READY", target: nil, createdAt: d0.addingTimeInterval(60)),
        .init(id: "p3", sha: "abab777abab777abab777abab777abab777abab", state: "ERROR", target: nil, createdAt: d0.addingTimeInterval(120)),
        .init(id: "p4", sha: "cdcd888cdcd888cdcd888cdcd888cdcd888cdcd", state: "READY", target: nil, createdAt: d0.addingTimeInterval(180)),
        .init(id: "p5", sha: "abab777abab777abab777abab777abab777abab", state: "READY", target: "production", createdAt: d0.addingTimeInterval(240))]
    check(Approvals.promoteTarget(approvedSHA: "abab777", previews: previews)?.id == "p2", "promote: the newest ready preview of that commit")
    check(Approvals.promoteTarget(approvedSHA: "eeee555", previews: previews) == nil, "promote: none of that commit: nothing")
    check(Approvals.promoteTarget(approvedSHA: "ab", previews: previews) == nil, "promote: a short SHA is no SHA")

    // 239: one read per project and commit in 2 min, calls counted.
    var cache = Approvals.CheckCache()
    cache.keep(project: "shop", sha: "abab777", have: 1, need: 2, calls: 3, now: d0)
    check(cache.fresh(project: "shop", sha: "abab777", now: d0.addingTimeInterval(119))! == (1, 2), "cache: fresh for 2 min")
    check(cache.fresh(project: "shop", sha: "abab777", now: d0.addingTimeInterval(120)) == nil, "cache: then asked again")
    check(cache.fresh(project: "shop", sha: "cdcd888", now: d0) == nil, "cache: another commit is another question")
    cache.failed(calls: 2)
    check(cache.calls == 5, "cache: every call counts, failed ones too")

    // 248: the diagnostics line names rules, never people.
    check(Approvals.diagnosticsLine(need: 2, have: 1, rules: ["requireCodeOwner", "approvals"], readable: true)
          == "Approvals: 1 of 2 (approvals, requireCodeOwner): missing 1", "diagnostics: rule and result")
    check(Approvals.diagnosticsLine(need: 1, have: 0, rules: [], readable: false).hasSuffix("not readable (locked)"), "diagnostics: unreadable is locked")
}

/// The property names of docs/deploy-center.schema.json (top level).
private func schemaKeys(_ team: URL) -> [String] {
    let url = team.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/deploy-center.schema.json")
    guard let d = try? Data(contentsOf: url), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
          let p = o["properties"] as? [String: Any] else { return [] }
    return Array(p.keys)
}
