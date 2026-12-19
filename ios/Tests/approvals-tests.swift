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
