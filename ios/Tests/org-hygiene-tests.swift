// Checks of ios/App/OrgHygiene.swift against ios/Tests/fixtures/org-hygiene/cases.json, the cases `deploys org-hygiene`
// (tests/x/org-hygiene.sh) is checked with too. Called from main.swift; ios/Tests/team-rules.sh runs them alone.

import Foundation

func runOrgHygieneTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("org-hygiene/cases.json")
    guard let data = try? Data(contentsOf: url),
          let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !cases.isEmpty else {
        check(false, "org hygiene: the fixture can be read"); return
    }
    for c in cases {
        let name = c["case"] as? String ?? "?"
        let r = OrgHygiene.score(OrgHygiene.facts(c["org"] as? [String: Any] ?? [:]))
        let want = (c["score"] as? NSNumber)?.intValue
        let wantFailing = c["failing"] as? [String] ?? [], wantUnknown = (c["unknown"] as? [String] ?? []).sorted()
        let same = r.score == want && r.failing == wantFailing && r.unknown.sorted() == wantUnknown
        check(same, "org hygiene: \(name)\(same ? "" : " (want \(String(describing: want)) \(wantFailing), have \(String(describing: r.score)) \(r.failing))")")
    }
    let r = OrgHygiene.score(.init(org: "acme-web", twoFactorRequired: true, basePermission: "read", publicReposByMembers: false,
                                   owners: 2, members: 5, without2FA: 0, outside: 1))
    check(r.score == 90 && r.checks.allSatisfy { !$0.detail.isEmpty } && !r.checks.contains { $0.detail.contains("member-") },
          "org hygiene: every check says what it saw, counts only")
}
