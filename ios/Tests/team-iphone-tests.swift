// Checks of the "iphone" rules of ios/App/TeamRules.swift against ios/Tests/fixtures/team/iphone-cases.json: which
// files are valid (`deploys team validate` agrees, tests/ios-rule-tests.sh), and what the phone decides with them.
// Called from main.swift; ios/Tests/team-rules.sh runs them alone.

import Foundation

func runTeamIphoneTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("team/iphone-cases.json")
    guard let data = try? Data(contentsOf: url),
          let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !cases.isEmpty else {
        check(false, "team iphone: the fixture can be read"); return
    }
    let iso = ISO8601DateFormatter()
    for c in cases {
        let name = c["case"] as? String ?? "?"
        guard let body = try? JSONSerialization.data(withJSONObject: c["file"] ?? [:]) else { check(false, "team iphone: \(name)"); continue }
        let f = TeamRules.parse(body)
        let valid = (c["valid"] as? NSNumber)?.boolValue ?? true
        check(f.problems.isEmpty == valid, "team iphone: \(name) is \(valid ? "valid" : "refused")\(f.problems.isEmpty == valid ? "" : " (\(f.problems))")")
        for (i, q) in (c["decide"] as? [[String: Any]] ?? []).enumerated() {
            let project = q["project"] as? String ?? "", want = q["want"] as? String ?? ""
            let action: TeamRules.Action
            switch q["action"] as? String {
            case "rollback": action = .rollback
            case "preview": action = .deploy(production: false)
            default: action = .deploy(production: true)
            }
            let d = TeamRules.decide(action, project: project, rules: TeamRules.rules(for: project, in: f), login: "dev-one",
                                     approvals: .found([]), now: iso.date(from: q["now"] as? String ?? "") ?? Date(),
                                     local: TimeZone(identifier: "UTC")!)
            let have = d.allowed ? "allowed" : (d.codes.first ?? "?")
            check(have == want, "team iphone: \(name) #\(i + 1) \(project) \(q["action"] as? String ?? "")\(have == want ? "" : " (want \(want), have \(have))")")
        }
    }
    let r = TeamRules.rules(for: "shop-web", in: TeamRules.parse(Data(#"{"approvals": 1}"#.utf8)))
    check(r.phoneDeploy && r.phoneHours == nil, "team iphone: without \"iphone\" the phone may deploy (the other rules still hold)")
}
