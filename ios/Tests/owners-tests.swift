// Checks of ios/App/Owners.swift against ios/Tests/fixtures/owners/cases.json, the files and projects
// `deploys deputies who` (tests/x/deputies.sh) is checked with too. Called from main.swift; ios/Tests/team-rules.sh runs
// them alone.

import Foundation

func runOwnersTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("owners/cases.json")
    guard let data = try? Data(contentsOf: url), let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let cases = all["cases"] as? [[String: Any]], !cases.isEmpty, let today = all["today"] as? String else {
        check(false, "owners: the fixture can be read"); return
    }
    let (o, d) = Owners.read(owners: ["owners": all["owners"] ?? [:]], deputies: ["deputies": all["deputies"] ?? [:]])
    for c in cases {
        let name = c["case"] as? String ?? "?"
        let w = Owners.who(c["project"] as? String ?? "", owners: o, deputies: d, today: today)
        let want = Owners.Who(owner: c["owner"] as? String, deputy: c["deputy"] as? String, until: c["until"] as? String)
        check(w == want, "owners: \(name)\(w == want ? "" : " (have \(w))")")
    }
    let (o2, d2) = Owners.read(owners: ["owners": ["shop": 3, "api": "team-api"]], deputies: ["deputies": ["team-api": ["from": "2026-01-01"]]])
    check(o2 == ["api": "team-api"] && d2.isEmpty, "owners: what does not fit is left out")
    let w = Owners.who("shop", owners: o, deputies: d, today: today)
    check(w.ask == "alex" && Owners.summary(w, project: "shop").contains("alex"), "owners: ask the stand-in while one holds")
    check(Owners.summary(Owners.Who(owner: nil, deputy: nil, until: nil), project: "wiki").contains("wiki"), "owners: a project without an owner")
}
