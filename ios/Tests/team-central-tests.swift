// The central team file (teamFileRepo of the managed configuration) against a project's own, checked against
// ios/Tests/fixtures/team/central-cases.json, the table `DEPLOYS_TEAM_FILE_REPO` of the CLI is checked with too
// (tests/x/team-central.sh). Called from main.swift; ios/Tests/team-rules.sh runs them alone (also on Linux).

import Foundation

func runTeamCentralTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("team/central-cases.json")
    guard let data = try? Data(contentsOf: url), let t = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let centralRepo = t["centralRepo"] as? String, let repo = t["repo"] as? String, let cases = t["cases"] as? [[String: Any]] else {
        check(false, "team central: the fixture can be read"); return
    }
    var files: [String: TeamRules.File] = [:]
    for (name, key) in [(centralRepo, "central"), (repo, "own")] {
        guard let o = t[key], let d = try? JSONSerialization.data(withJSONObject: o) else { check(false, "team central: \(key) in the fixture"); return }
        files[name] = TeamRules.parse(d)
        check(files[name]!.problems.isEmpty, "team central: \(key) reads without problems \(files[name]!.problems)")
    }
    for c in cases {
        let name = c["name"] as? String ?? "?", project = c["project"] as? String ?? ""
        let central = (c["central"] as? Bool) == true ? centralRepo : nil
        guard let source = DeployGate.teamSource(central: central, repo: repo, rootDirectory: "apps/web"), let file = files[source.repo] else {
            check(false, "team central: \(name): no file"); continue
        }
        let r = TeamRules.rules(for: project, in: file)
        check(r.approvals == (c["approvals"] as? NSNumber)?.intValue, "team central: \(name): approvals \(r.approvals)")
        check(r.freeze.compactMap(\.reason) == c["freeze"] as? [String] ?? [], "team central: \(name): freezes")
        check((r.window != nil) == (c["window"] as? Bool), "team central: \(name): window")
        check(r.ignored == (c["ignored"] as? Bool), "team central: \(name): ignored")
        check(r.observers.map(\.login) == c["observers"] as? [String] ?? [], "team central: \(name): observers")
    }
    check(DeployGate.teamSource(central: centralRepo, repo: repo, rootDirectory: "apps/web")?.folder == nil, "team central: only the root of the central repo")
    check(DeployGate.teamSource(central: nil, repo: repo, rootDirectory: "apps/web")?.folder == "apps/web", "team central: without it the project's folder")
    check(DeployGate.teamSource(central: centralRepo, repo: nil, rootDirectory: nil)?.repo == centralRepo, "team central: it holds for a foreign host too")
    check(DeployGate.teamSource(central: nil, repo: nil, rootDirectory: nil) == nil, "team central: neither: no file")
}

// "freeze": {"holidays": "DE-BY"}: the days of ios/Tests/fixtures/team/holiday-freeze-cases.json, as tests/x/team-holidays.sh.
func runHolidayFreezeTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("team/holiday-freeze-cases.json")
    guard let data = try? Data(contentsOf: url), let t = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let cases = t["cases"] as? [[String: Any]], let refused = t["refused"] as? [String] else {
        check(false, "holiday freeze: the fixture can be read"); return
    }
    for c in cases {
        let got = TeamRules.holidayFreezes(c["holidays"] as? String ?? "", first: c["first"] as? String ?? "", last: c["last"] as? String ?? "",
                                           reason: c["reason"] as? String, tz: nil)
        check(got?.map { [$0.from, $0.to, $0.reason ?? ""] } == c["want"] as? [[String]], "holiday freeze: \(c["name"] as? String ?? "?")")
    }
    for code in refused {
        check(TeamRules.holidayFreezes(code, first: "2027-01-01", last: "2027-12-31", reason: nil, tz: nil) == nil, "holiday freeze: \(code) is refused")
    }
    let iso = ISO8601DateFormatter()
    let now = iso.date(from: "2026-12-01T00:00:00Z")!
    let file = TeamRules.parse(Data(#"{"freeze": {"holidays": "DE-BY", "tz": "Europe/Berlin"}}"#.utf8), now: now)
    check(file.problems.isEmpty, "holiday freeze: a file reads without problems \(file.problems)")
    let r = TeamRules.rules(for: "web", in: file)
    check(TeamRules.activeFreeze(r.freeze, now: iso.date(from: "2026-12-26T12:00:00Z")!)?.reason == "Christmas Day, St Stephen's Day", "holiday freeze: closed on the 26th")
    check(TeamRules.activeFreeze(r.freeze, now: iso.date(from: "2026-12-27T12:00:00Z")!) == nil, "holiday freeze: open on the 27th")
    check(!TeamRules.parse(Data(#"{"freeze": {"holidays": "DE-XX"}}"#.utf8), now: now).problems.isEmpty, "holiday freeze: an unknown state is a problem")
    check(!TeamRules.parse(Data(#"{"freeze": {"holidays": "DE", "from": "2026-01-01"}}"#.utf8), now: now).problems.isEmpty, "holiday freeze: not with from")
}
