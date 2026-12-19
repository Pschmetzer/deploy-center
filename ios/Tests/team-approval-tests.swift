// The two-person rule on the phone and on the Mac: ios/App/TeamRules.swift (reviews, labels, write access, expiry)
// against ios/Tests/fixtures/team/approval-cases.json, the cases tests/ios-rule-tests.sh runs through lib/team.sh with
// a fake gh. The cases hold GitHub's own answers. Called from main.swift; ios/Tests/team-rules.sh runs them alone.

import Foundation

func runTeamApprovalTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("team/approval-cases.json")
    guard let data = try? Data(contentsOf: url),
          let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !cases.isEmpty else {
        check(false, "team approvals: the fixture can be read"); return
    }
    func s(_ o: Any?) -> String? { o as? String }
    for c in cases {
        let name = s(c["case"]) ?? "?", me = s(c["me"]) ?? "", sha = s(c["sha"]) ?? ""
        let pulls: [TeamRules.Pull] = (c["prs"] as? [[String: Any]] ?? []).map { p in
            TeamRules.Pull(number: (p["number"] as? NSNumber)?.intValue ?? 0, url: s(p["html_url"]),
                           head: s((p["head"] as? [String: Any])?["sha"]),
                           labels: (p["labels"] as? [[String: Any]] ?? []).compactMap { s($0["name"]) },
                           reviews: (p["reviews"] as? [[String: Any]] ?? []).map { r in
                               TeamRules.Review(login: s((r["user"] as? [String: Any])?["login"]) ?? "", state: s(r["state"]) ?? "",
                                                commitID: s(r["commit_id"]), submittedAt: s(r["submitted_at"]), url: s(r["html_url"]),
                                                association: s(r["author_association"]))
                           },
                           headDate: s(p["headDate"]))
        }
        let issues: [TeamRules.Issue] = (c["issues"] as? [[String: Any]] ?? []).map { i in
            TeamRules.Issue(number: (i["number"] as? NSNumber)?.intValue ?? 0, url: s(i["html_url"]), title: s(i["title"]) ?? "",
                            body: s(i["body"]) ?? "", labels: (i["labels"] as? [[String: Any]] ?? []).compactMap { s($0["name"]) })
        }
        var events: [Int: [TeamRules.LabelEvent]] = [:]
        for (k, v) in c["events"] as? [String: Any] ?? [:] {
            events[Int(k) ?? -1] = (v as? [[String: Any]] ?? []).filter { s($0["event"]) == "labeled" }.map { e in
                TeamRules.LabelEvent(label: s((e["label"] as? [String: Any])?["name"]) ?? "", actor: s((e["actor"] as? [String: Any])?["login"]) ?? "",
                                     createdAt: s(e["created_at"]))
            }
        }
        let stale = (c["dismissStale"] as? Bool) ?? false
        let members = (c["membersOnly"] as? Bool) ?? false
        let all = TeamRules.fromReviews(pulls, me: me, dismissStale: stale, membersOnly: members)
            + TeamRules.fromLabels(pulls: pulls, issues: TeamRules.naming(issues, sha: sha), events: events, me: me, dismissStale: stale,
                                   membersOnly: members, members: (c["orgMembers"] as? [String]).map(Set.init))
        let counted = TeamRules.counted(all, canPush: Set((c["writers"] as? [String]) ?? []))
        let now = ISO8601DateFormatter().date(from: s(c["now"]) ?? "") ?? Date()
        let r = TeamRules.expire(counted, validHours: (c["validHours"] as? NSNumber)?.intValue, now: now)
        let have = r.have.map(\.user).sorted(), gone = r.expired.map(\.0.user).sorted()
        let want = ((c["want"] as? [String]) ?? []).sorted(), wantGone = ((c["expired"] as? [String]) ?? []).sorted()
        check(have == want && gone == wantGone, "team approvals: \(name)\(have == want && gone == wantGone ? "" : " (want \(want) \(wantGone), have \(have) \(gone))")")
        let blocked = TeamRules.counted(TeamRules.changesRequested(pulls, me: me), canPush: Set((c["writers"] as? [String]) ?? []))
            .map(\.user).sorted()
        let wantBlocked = ((c["changesRequested"] as? [String]) ?? []).sorted()
        check(blocked == wantBlocked, "team changes requested: \(name)\(blocked == wantBlocked ? "" : " (want \(wantBlocked), have \(blocked))")")
    }

    // blockOnChangesRequested: off by default; when on, a request for changes refuses a production deploy however
    // many approvals there are, and only that (preview and rollback stay allowed).
    let monday = ISO8601DateFormatter().date(from: "2026-12-21T10:00:00Z")!
    let two = [TeamRules.Approval(user: "dev-two", via: "review on PR #7", url: nil, at: nil),
               TeamRules.Approval(user: "dev-four", via: "review on PR #7", url: nil, at: nil)]
    let asks = [TeamRules.Approval(user: "dev-three", via: "changes requested on PR #7", url: nil, at: nil)]
    func file(_ json: String) -> TeamRules.File { TeamRules.parse(Data(json.utf8)) }
    var off = TeamRules.rules(for: "shop", in: file(#"{"approvals": 1}"#))
    check(!off.blockOnChangesRequested, "team changes requested: off by default")
    var d = TeamRules.decide(.deploy(production: true), project: "shop", rules: off, login: "dev-one", approvals: .found(two), now: monday,
                             changesRequested: asks)
    check(d.allowed, "team changes requested: ignored while off")
    let on = TeamRules.rules(for: "shop", in: file(#"{"approvals": 1, "blockOnChangesRequested": true}"#))
    check(on.blockOnChangesRequested, "team changes requested: read from the top of the file")
    d = TeamRules.decide(.deploy(production: true), project: "shop", rules: on, login: "dev-one", approvals: .found(two), now: monday,
                         changesRequested: asks)
    check(!d.allowed && d.codes == ["approvals.blocked"] && d.reasons.joined().contains("dev-three"), "team changes requested: refuses with two approvals")
    d = TeamRules.decide(.deploy(production: true), project: "shop", rules: on, login: "dev-one", approvals: .found(two), now: monday)
    check(d.allowed, "team changes requested: allowed once resolved")
    d = TeamRules.decide(.rollback, project: "shop", rules: on, login: "dev-one", approvals: nil, now: monday, changesRequested: asks)
    check(d.allowed, "team changes requested: a rollback still goes")
    off = TeamRules.rules(for: "shop", in: file(#"{"approvals": 1, "projects": {"shop": {"blockOnChangesRequested": true}}}"#))
    check(off.blockOnChangesRequested, "team changes requested: read per project")
    let other = TeamRules.rules(for: "blog", in: file(#"{"approvals": 1, "blockOnChangesRequested": true, "projects": {"blog": {"blockOnChangesRequested": false}}}"#))
    check(!other.blockOnChangesRequested, "team changes requested: a project can turn it off")
    check(!TeamRules.rules(for: "shop", in: file(#"{"approvals": 1}"#)).dismissStale, "team dismissStale: off by default")
    check(TeamRules.rules(for: "shop", in: file(#"{"approvals": 1, "dismissStale": true}"#)).dismissStale, "team dismissStale: read from the top")
    check(!TeamRules.rules(for: "shop", in: file(#"{"dismissStale": true, "projects": {"shop": {"dismissStale": false}}}"#)).dismissStale,
          "team dismissStale: a project can turn it off")
    check(file(#"{"dismissStale": "yes"}"#).problems.contains { $0.contains("dismissStale") }, "team dismissStale: a wrong type is a problem")
    check(!TeamRules.rules(for: "shop", in: file(#"{"approvals": 1}"#)).membersOnly
          && TeamRules.rules(for: "shop", in: file(#"{"membersOnly": true}"#)).membersOnly
          && !TeamRules.rules(for: "shop", in: file(#"{"membersOnly": true, "projects": {"shop": {"membersOnly": false}}}"#)).membersOnly,
          "team membersOnly: off by default, from the top, a project can turn it off")
    check(file(#"{"membersOnly": "yes"}"#).problems.contains { $0.contains("membersOnly") }, "team membersOnly: a wrong type is a problem")
    check(TeamRules.isBot("ci-helper[bot]") && TeamRules.isBot("Renovate[BOT]") && !TeamRules.isBot("dev-bot"), "team approvals: bots by the [bot] suffix")
    let bad = file(#"{"blockOnChangesRequested": "yes"}"#)
    check(bad.problems.contains { $0.contains("blockOnChangesRequested") }, "team changes requested: a wrong type is a problem")
}
