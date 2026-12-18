// Fixes from the list "Mac app A-L" (17.12.2026), batch 3: forecast and health.
import Foundation

func suite_ideen_al3() {
    func day(_ d: String, _ b: Double) -> Costs.Day { Costs.Day(day: d, total: b, build: b) }
    let nov = (1...9).map { day(String(format: "2026-11-%02d", $0), 2) } + [day("2026-11-10", 1)]
    expect("al3: shuffled days give the same estimate", CostForecast.monthEstimate(Array(nov.reversed()), today: "2026-11-10") ?? -1,
           CostForecast.monthEstimate(nov, today: "2026-11-10") ?? -2)
    let old = (1...8).map { day(String(format: "2026-11-%02d", $0), 1) } + [day("2026-11-09", 5)]
    expect("al3: the pace is the newest 7 days, not the first 7", CostForecast.monthEstimate(Array(old.reversed()), today: "2026-11-10") ?? -1,
           CostForecast.monthEstimate(old, today: "2026-11-10") ?? -2)
    setenv("DEPLOYS_CONFIG", "/tmp/al3-config", 1)
    expect("al3: prices follow DEPLOYS_CONFIG", PlatformSwitch.pricesURL.path, "/tmp/al3-config/prices.json")
    unsetenv("DEPLOYS_CONFIG")
    expect("al3: and the home folder without it", PlatformSwitch.pricesURL.path.hasSuffix("/.config/deploys/prices.json"), true)
}
