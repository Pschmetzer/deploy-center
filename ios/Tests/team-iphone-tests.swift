// Checks of the "iphone" rules of ios/App/TeamRules.swift against ios/Tests/fixtures/team/iphone-cases.json: which
// files are valid (`deploys team validate` agrees, tests/ios-rule-tests.sh), and what the phone decides with them.
// Called from main.swift; ios/Tests/team-rules.sh runs them alone.

import Foundation

/// What the app decides for a team file: DeployGate.decide, as PhoneStoreGate asks it before Face ID, with what GitHub
/// said about the approvals already read (`read`; nil: not asked). The tests of the team rules go through here.
func phoneGate(_ kind: Policy.Kind, _ file: Data, project: String, login: String? = "dev-one",
               read: ApprovalFetch.Result? = ApprovalFetch.Result(), now: Date) -> DeployGate.Outcome {
    var i = DeployGate.Input(kind: kind, project: project, sha: "3f2a9c1d4e5f60718293a4b5c6d7e8f901234567")
    i.team = .found(file); i.login = login; i.approvals = read; i.now = now; i.local = TimeZone(identifier: "UTC")!
    return DeployGate.decide(i)
}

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
            let kind = Policy.Kind(rawValue: q["action"] as? String ?? "") ?? .deploy
            let d = phoneGate(kind, body, project: project, now: iso.date(from: q["now"] as? String ?? "") ?? Date()).decision
            // Every reason the app gives, in its order.
            let have = d.allowed ? "allowed" : d.codes.joined(separator: ",")
            check(have == want, "team iphone: \(name) #\(i + 1) \(project) \(q["action"] as? String ?? "")\(have == want ? "" : " (want \(want), have \(have))")")
        }
    }
    let r = TeamRules.rules(for: "shop-web", in: TeamRules.parse(Data(#"{"approvals": 1}"#.utf8)))
    check(r.phoneDeploy && r.phoneHours == nil, "team iphone: without \"iphone\" the phone may deploy (the other rules still hold)")
}
