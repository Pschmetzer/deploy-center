// Checks of ios/App/FreezeBreach.swift against ios/Tests/fixtures/freeze-breaches/cases.json, the cases
// `deploys freeze-breaches` (tests/x/freeze-breaches.sh) is checked with too. Called from main.swift;
// ios/Tests/team-rules.sh runs them alone.

import Foundation

func runFreezeBreachTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("freeze-breaches/cases.json")
    guard let data = try? Data(contentsOf: url),
          let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !cases.isEmpty else {
        check(false, "freeze breaches: the fixture can be read"); return
    }
    for c in cases {
        let name = c["case"] as? String ?? "?"
        let entries = (c["journal"] as? [[String: Any]] ?? []).map {
            FreezeBreach.Entry(at: $0["at"] as? String ?? "", platform: $0["platform"] as? String, name: $0["name"] as? String ?? "", result: $0["result"] as? String ?? "")
        }
        let now = Date(timeIntervalSince1970: (c["now"] as? NSNumber)?.doubleValue ?? 0)
        guard case .success(let r) = FreezeBreach.report(file: c["file"] as? [String: Any] ?? [:], entries: entries, now: now,
                                                          days: (c["days"] as? NSNumber)?.intValue ?? 90) else {
            check(false, "freeze breaches: \(name) (refused)"); continue
        }
        let have = r.breaches.map { [$0.entry.at, $0.entry.name, $0.entry.result, $0.freeze] }
        let haveGlass = r.breakGlass.map { [$0.entry.at, $0.entry.name] }
        let want = c["breaches"] as? [[String]] ?? [], wantGlass = c["breakGlass"] as? [[String]] ?? []
        check(have == want && haveGlass == wantGlass, "freeze breaches: \(name)\(have == want && haveGlass == wantGlass ? "" : " (want \(want) \(wantGlass), have \(have) \(haveGlass))")")
    }
    let bad: [String: Any] = ["freeze": ["from": "2026-12-20", "to": "2026-12-21", "tz": "Mars/Olympus"]]
    check(FreezeBreach.report(file: bad, entries: [], now: Date(), days: 90) == .failure(.unknownZone("Mars/Olympus")),
          "freeze breaches: an unknown zone is refused, not ignored")
    check(FreezeBreach.date("2026-12-22T10:00:00.250Z") == FreezeBreach.date("2026-12-22T10:00:00Z"), "freeze breaches: fractions of a second are cut")
    check(FreezeBreach.summary(.init(breaches: [], breakGlass: []), days: 90).contains("90"), "freeze breaches: a summary")
}
