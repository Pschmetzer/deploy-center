// Checks of ios/App/ChangeClass.swift against ios/Tests/fixtures/change-class/cases.json, the cases `deploys cab`
// (tests/x/cab.sh) is checked with too. Called from main.swift; ios/Tests/team-rules.sh runs them alone (also on Linux).

import Foundation

func runChangeClassTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("change-class/cases.json")
    guard let data = try? Data(contentsOf: url),
          let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !cases.isEmpty else {
        check(false, "change class: the fixture can be read"); return
    }
    for c in cases {
        let name = c["case"] as? String ?? "?", want = c["want"] as? String ?? ""
        let have = ChangeClass.classify(project: c["project"] as? [String: Any] ?? [:]).changeClass.rawValue
        check(have == want, "change class: \(name) (want \(want), have \(have))")
    }
    let mig = ChangeClass.classify(level: "red", kinds: ["migrations", "lockfile", "migrations"], files: 60, titles: [])
    check(mig.why == ["touches: migrations", "60 files"], "change class: why names each kind once and the size")
    check(ChangeClass.isEmergency("SEV 2: payments down") && ChangeClass.isEmergency("[P0] fix") && !ChangeClass.isEmergency("p01 report"),
          "change class: the emergency words are whole words")
    check(ChangeClass.allCases.allSatisfy { !$0.label.isEmpty && !$0.hint.isEmpty }, "change class: every class has a label and a hint")
}
