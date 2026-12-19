// Checks of ios/App/ReleaseTrain.swift against ios/Tests/fixtures/release-train/cases.json, the cases `deploys release-train`
// (tests/x/release-train.sh) is checked with too. Called from main.swift; ios/Tests/team-rules.sh runs them alone.

import Foundation

func runReleaseTrainTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("release-train/cases.json")
    guard let data = try? Data(contentsOf: url),
          let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !cases.isEmpty else {
        check(false, "release train: the fixture can be read"); return
    }
    for c in cases {
        let name = c["case"] as? String ?? "?"
        let file = c["file"] as? [String: Any] ?? [:]
        let now = Date(timeIntervalSince1970: (c["now"] as? NSNumber)?.doubleValue ?? 0)
        let want = (c["want"] as? [[String: Any]] ?? []).map { "\($0["date"] as? String ?? "") \(($0["epoch"] as? NSNumber)?.intValue ?? 0) \($0["skipped"] as? String ?? "-")" }
        let wantProjects = c["projects"] as? [String] ?? []
        guard case .success(let deps) = ReleaseTrain.departures(file, now: now, count: (c["count"] as? NSNumber)?.intValue ?? 0),
              case .success(let t) = ReleaseTrain.train(file) else { check(false, "release train: \(name) (refused)"); continue }
        let have = deps.map { "\($0.date) \($0.epoch) \($0.skipped ?? "-")" }
        check(have == want && t.projects == wantProjects, "release train: \(name)\(have == want ? "" : " (want \(want), have \(have))")")
    }
    check(ReleaseTrain.train(["version": 1]) == .failure(.noTrain), "release train: none in the file")
    check(ReleaseTrain.train(["releaseTrain": ["days": ["friday"], "at": "14:00"]]) == .failure(.badTrain), "release train: a wrong day is refused")
    check(ReleaseTrain.train(["releaseTrain": ["days": ["fri"], "at": "25:00"]]) == .failure(.badTrain), "release train: a wrong time is refused")
    check(ReleaseTrain.train(["releaseTrain": ["days": ["fri"], "at": "14:00", "tz": "Mars/Olympus"]]) == .failure(.unknownZone("Mars/Olympus")),
          "release train: an unknown zone is refused")
    let bad: [String: Any] = ["releaseTrain": ["days": ["fri"], "at": "14:00"], "freeze": ["from": "2027-01-01", "to": "2027-01-02", "tz": "Mars/Olympus"]]
    check(ReleaseTrain.departures(bad, now: Date(timeIntervalSince1970: 1797847200), count: 2) == .failure(.unknownZone("Mars/Olympus")),
          "release train: a freeze in an unknown zone is refused, not ignored")
    let t = ReleaseTrain.Train(days: ["wed"], at: "14:00", tz: "Europe/Berlin", projects: ["shop-api", "shop-web"])
    check(ReleaseTrain.summary(t, .init(date: "2026-12-23", day: "wed", epoch: 0, skipped: nil)).contains("2026-12-23 14:00 Europe/Berlin, 2"),
          "release train: the summary names the day, time, zone and count")
    check(!ReleaseTrain.summary(t, nil).isEmpty, "release train: a summary without a departure")
}
