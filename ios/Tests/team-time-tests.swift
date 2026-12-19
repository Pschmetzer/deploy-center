// The shared window and freeze of deploy-center.json on the phone and on the Mac: ios/App/TeamRules.swift (through its
// parser) against ios/Tests/fixtures/team/time-cases.json, the cases tests/ios-rule-tests.sh runs through lib/team.sh.
// Called from main.swift; ios/Tests/team-rules.sh runs them alone (also on Linux).

import Foundation

func runTeamTimeTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("team/time-cases.json")
    guard let data = try? Data(contentsOf: url),
          let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !cases.isEmpty else {
        check(false, "team time: the fixture can be read"); return
    }
    let utc = TimeZone(identifier: "UTC")!
    let iso = ISO8601DateFormatter()
    for c in cases {
        let name = c["case"] as? String ?? "?", want = c["want"] as? String ?? ""
        guard let now = iso.date(from: c["now"] as? String ?? "") else { check(false, "team time: \(name): its time"); continue }
        var project: [String: Any] = [:]
        if let w = c["window"] { project["window"] = w }
        if let f = c["freeze"] { project["freeze"] = f }
        guard let file = try? JSONSerialization.data(withJSONObject: ["projects": ["shop-web": project]]) else { continue }
        let parsed = TeamRules.parse(file)
        let rules = TeamRules.rules(for: "shop-web", in: parsed)
        var have = "open"
        if TeamRules.activeFreeze(rules.freeze, now: now) != nil { have = "freeze" }
        else if let w = rules.window, !TeamRules.windowOpen(w, now: now, local: utc) { have = "window" }
        check(have == want && parsed.problems.isEmpty, "team time: \(name)\(have == want ? "" : " (want \(want), have \(have))")\(parsed.problems.isEmpty ? "" : " problems: \(parsed.problems)")")
    }
}
