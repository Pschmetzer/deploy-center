// Checks of the central team repo (the managed teamFileRepo, TeamRules.place) against
// ios/Tests/fixtures/team/central-cases.json, the table `deploys` (tests/x/team-central.sh) is checked with too: which
// file counts, and what it says for a project. Called from main.swift; ios/Tests/team-rules.sh runs them on Linux too.

import Foundation

func runTeamCentralTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("team/central-cases.json")
    guard let data = try? Data(contentsOf: url), let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let files = top["files"] as? [String: Any], let cases = top["cases"] as? [[String: Any]], !cases.isEmpty else {
        check(false, "central team repo: the fixture can be read"); return
    }
    for c in cases {
        let central = c["central"] as? Bool == true ? "acme/rules" : nil
        let place = TeamRules.place(central: central, repo: "acme/shop", rootDirectory: "web")
        let which = place?.repo == "acme/rules" ? "central" : "repo"
        guard let file = files[which], let raw = try? JSONSerialization.data(withJSONObject: file), let project = c["project"] as? String else {
            check(false, "central team repo: a case can be read"); continue
        }
        let r = TeamRules.rules(for: project, in: TeamRules.parse(raw))
        let name = c["name"] as? String ?? project
        check(r.problems.isEmpty && r.approvals == c["approvals"] as? Int && r.dismissStale == c["dismissStale"] as? Bool
              && r.ignored == c["ignored"] as? Bool && r.freeze.compactMap(\.reason).sorted() == c["freezes"] as? [String]
              && r.observers.map(\.login).sorted() == c["observers"] as? [String], "central team repo: \(name)")
    }
    check(TeamRules.place(central: "acme/rules", repo: "acme/shop", rootDirectory: "web")?.folder == nil
          && TeamRules.place(central: nil, repo: "acme/shop", rootDirectory: "web")?.folder == "web", "central team repo: read at its root only")
    check(TeamRules.place(central: nil, repo: nil, rootDirectory: nil) == nil
          && TeamRules.place(central: "acme/rules", repo: nil, rootDirectory: nil)?.repo == "acme/rules", "central team repo: also for a project without a GitHub repo")
}
