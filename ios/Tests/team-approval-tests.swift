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
                                                commitID: s(r["commit_id"]), submittedAt: s(r["submitted_at"]), url: s(r["html_url"]))
                           })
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
        let all = TeamRules.fromReviews(pulls, me: me)
            + TeamRules.fromLabels(pulls: pulls, issues: TeamRules.naming(issues, sha: sha), events: events, me: me)
        let counted = TeamRules.counted(all, canPush: Set((c["writers"] as? [String]) ?? []))
        let now = ISO8601DateFormatter().date(from: s(c["now"]) ?? "") ?? Date()
        let r = TeamRules.expire(counted, validHours: (c["validHours"] as? NSNumber)?.intValue, now: now)
        let have = r.have.map(\.user).sorted(), gone = r.expired.map(\.0.user).sorted()
        let want = ((c["want"] as? [String]) ?? []).sorted(), wantGone = ((c["expired"] as? [String]) ?? []).sorted()
        check(have == want && gone == wantGone, "team approvals: \(name)\(have == want && gone == wantGone ? "" : " (want \(want) \(wantGone), have \(have) \(gone))")")
    }
}
