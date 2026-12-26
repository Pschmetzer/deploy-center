// Checks of ios/App/CostLogic.swift and the cost parts of the phone feed (IDEEN-74 M): clean numbers, trend, the forecast
// against the cases `deploys forecast` checks too, budget steps, cost centers, CSV, a spike, the routine texts, and a feed
// from an older Mac without the new fields. Made-up projects only. Called from main.swift; ios/Tests/team-rules.sh runs
// them alone (also on Linux).

import Foundation

func runCostTests(fixtures: String) {
    let iso = ISO8601DateFormatter()
    func at(_ s: String) -> Date { iso.date(from: s)! }
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    let en = Locale(identifier: "en_US")

    // Clean numbers (989)
    check(CostLogic.clean(-1) == nil && CostLogic.clean(.nan) == nil && CostLogic.clean(.infinity) == nil && CostLogic.clean(nil) == nil && CostLogic.clean(0) == 0,
          "costs: negative, NaN and infinite are dropped")

    // Trend (944)
    check(CostLogic.trend(now: 12, before: 10) == .up(20) && CostLogic.trend(now: 8, before: 10) == .down(20), "costs: trend up and down")
    check(CostLogic.trend(now: 10.3, before: 10) == .same && CostLogic.trend(now: 5, before: 0) == .new && CostLogic.trend(now: 0, before: 0) == nil
          && CostLogic.trend(now: nil, before: 3) == nil && CostLogic.trend(now: .nan, before: 3) == nil, "costs: same, new, unknown")
    check(CostLogic.says(.up(20)) == "↑ 20 %" && CostLogic.says(.down(5)) == "↓ 5 %" && CostLogic.says(.new) == "new", "costs: trend words")
    let fourteen: [Double?] = [1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2]
    check(CostLogic.week(fourteen).map { [$0.now, $0.before] } == [14, 7] && CostLogic.week([1, nil] + Array(repeating: 1, count: 12)) == nil
          && CostLogic.week([1, 2]) == nil, "costs: a week against the one before, unknown days")

    // Forecast: the same cases as `deploys forecast` (951, 952)
    let url = URL(fileURLWithPath: fixtures + "/cost-forecast/cases.json")
    if let data = try? Data(contentsOf: url), let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let cases = doc["cases"] as? [[String: Any]] {
        for c in cases {
            let now = at(c["now"] as! String)
            let f = CostLogic.forecast(spent: c["spent"] as? Double, limit: c["limit"] as? Double, now: now)
            let ok = f.day == c["day"] as? Int && f.daysInMonth == c["daysInMonth"] as? Int && f.projected == c["projected"] as? Double
                && f.uncertain == c["uncertain"] as? Bool && f.warning == c["warning"] as? String && f.reachedOn == c["reachedOn"] as? String
            check(ok, "costs: forecast like deploys forecast, \(c["now"] as! String)")
        }
        check(cases.count == 7, "costs: the forecast cases are read")
    } else { check(false, "costs: the forecast cases are read") }

    // Per project (953, 955)
    let top: [PhoneFeed.CostTop] = [
        .init(name: "shop-web", center: "marketing", builds: 4, failed: 1, minutes: 10, usd: 5, failedUsd: 1.25),
        .init(name: "shop-api", center: "platform", builds: 2, failed: 2, minutes: 6, usd: 3, failedUsd: 3),
        .init(name: "help", center: nil, builds: 1, failed: 0, minutes: 2, usd: 1, failedUsd: 0),
        .init(name: "old", center: nil, builds: 1, failed: 0, minutes: 1, usd: nil, failedUsd: nil),
    ]
    check(CostLogic.perDeploy(usd: 5, builds: 4) == 1.25 && CostLogic.perDeploy(usd: 5, builds: 0) == nil && CostLogic.perDeploy(usd: nil, builds: 2) == nil,
          "costs: per deploy")
    check(CostLogic.dearestFailure(top)?.name == "shop-api" && CostLogic.dearestFailure([top[2]]) == nil && CostLogic.dearestFailure(nil) == nil,
          "costs: the dearest failure")

    // Money (958)
    check(CostLogic.money(12.5, currency: "USD", locale: en) == "$12.50" && CostLogic.money(1234, currency: nil, locale: en) == "$1,234",
          "costs: money in the device's format")
    check(CostLogic.money(12.5, currency: "EUR", locale: Locale(identifier: "de_DE")).contains("12,50"), "costs: German format")

    // Budget (950, 984, 986)
    check([nil, 10, 50, 79, 80, 99, 100, 140].map { CostLogic.budgetStep(percent: $0) } == [0, 0, 50, 50, 80, 80, 100, 100], "costs: budget steps")
    check(CostLogic.budgetNoteId(percent: 85, now: at("2026-12-18T10:00:00Z"), calendar: utc) == "budget:2026-12:80"
          && CostLogic.budgetNoteId(percent: 85, now: at("2027-01-02T10:00:00Z"), calendar: utc) == "budget:2027-01:80"
          && CostLogic.budgetNoteId(percent: 20, now: Date(), calendar: utc) == nil, "costs: each step once a month, a new month starts again")
    check(CostLogic.budgetNote(percent: 85) == "85 % of the monthly budget used" && CostLogic.budgetNote(percent: 100) == "The monthly budget is used up",
          "costs: budget notes")
    check(CostLogic.light(percent: 50) == .green && CostLogic.light(percent: 80) == .yellow && CostLogic.light(percent: 100) == .red && CostLogic.light(percent: nil) == nil,
          "costs: project light")
    check(CostLogic.budgetHint(percent: 96) == "Budget 96 % used: this deploy costs more." && CostLogic.budgetHint(percent: 94) == nil, "costs: hint in the deploy question")

    // Cost centers (945, 946, 962, 963, 965)
    let map = ["shop-*": "marketing", "shop-api": "platform", "s*": "misc"]
    check(CostLogic.center("shop-api", in: map) == "platform" && CostLogic.center("shop-web", in: map) == "marketing" && CostLogic.center("site", in: map) == "misc"
          && CostLogic.center("help", in: map) == nil && CostLogic.center("x", in: nil) == nil, "costs: center by name, then the longest prefix")
    let rows = CostLogic.centers(top)
    check(rows.map(\.center) == ["marketing", "platform", "(none)"] && rows.map(\.share) == [56, 33, 11] && rows.map(\.share).reduce(0, +) == 100,
          "costs: centers with shares adding up to 100")
    check(rows[2].projects == ["help"], "costs: an unpriced project is left out")
    check(CostLogic.centers([]) == [], "costs: no centers")
    let csv = CostLogic.csv([.init(name: "=cmd", center: "a,b", usd: 1.5), .init(name: "x", usd: nil)])
    check(csv == "project,center,days,usd\n\"'=cmd\",\"a,b\",7,1.50\n\"x\",\"\",7,\n", "costs: CSV, defused and quoted, unknown empty")
    let report = CostLogic.centerReport(rows, locale: en)
    check(report.contains("• marketing: $5.00 (56 %) – shop-web") && report.hasSuffix("price per minute set on the Mac."), "costs: the center report")

    // Spend limit (971)
    check(CostLogic.spendStatus(limit: 200, spent: 150, paused: false, locale: en) == "Pauses at $200 ($50.00 left)"
          && CostLogic.spendStatus(limit: 200, spent: 150, paused: false, locale: Locale(identifier: "de_DE")) == "Pauses at 200\u{a0}$ (50,00\u{a0}$ left)"
          && CostLogic.spendStatus(limit: 200, spent: nil, paused: true, locale: en) == "Paused: the spend limit of $200 is reached"
          && CostLogic.spendStatus(limit: nil, spent: 1, paused: true) == nil, "costs: spend status")

    // Spike (975, 976)
    check(CostLogic.spike([2, 2, 2, 2, 2, 9]) == 4.5 && CostLogic.spike([2, 2, 2, 2, 2, 5]) == nil, "costs: a day 3× the median")
    check(CostLogic.spike([1, 9]) == nil && CostLogic.spike([0, 0, 0, 5]) == nil && CostLogic.spike([1, nil, 1, 1, nil]) == nil && CostLogic.spike(nil) == nil,
          "costs: too few values, a median of 0, an unknown last day")
    check(CostLogic.spikeNote(6) == "Builds cost 6.0× the usual today", "costs: spike note")

    // Routine (961, 974, 981, 987)
    var f = PhoneFeed(format: PhoneFeed.format, at: "2026-12-18T15:00:00Z")
    f.costs = .init(builds: 9, minutes: 20, usd: 9, priced: true, complete: true, days: 7, currency: "USD", failedMinutes: 5, failedUsd: 4.25,
                    perDayUsd: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2.5, 6.5], top: top)
    f.deploys = .init(day: "2026-12-18", total: 1)
    let gmt = TimeZone(secondsFromGMT: 0)!
    check(CostLogic.yesterday(f, shownAt: at("2026-12-18T20:00:00Z"), timeZone: gmt)?.hasPrefix("Builds yesterday:") == true, "costs: yesterday for the morning note")
    check(CostLogic.yesterday(f, shownAt: at("2026-12-19T08:00:00Z"), timeZone: gmt) == nil, "costs: a note read the next day names no yesterday")
    var g = f; g.costs?.perDayUsd = [nil, nil]
    check(CostLogic.yesterday(g, shownAt: at("2026-12-18T20:00:00Z"), timeZone: gmt) == nil, "costs: yesterday unknown")
    check(CostLogic.monthEnd(at("2026-12-31T10:00:00Z"), calendar: utc) && !CostLogic.monthEnd(at("2026-12-30T10:00:00Z"), calendar: utc)
          && CostLogic.monthEnd(at("2028-02-29T10:00:00Z"), calendar: utc), "costs: month end")
    let tips = CostLogic.tips(f)
    check(tips.count == 2 && tips[0].hasPrefix("25 % of the build minutes") && tips[1].hasPrefix("shop-web costs more than half"), "costs: tips for failed builds and one dear project")
    var h = f; h.costs?.failedMinutes = 0; h.costs?.top = [.init(name: "big", usd: 8), .init(name: "small", usd: 1)]
    check(CostLogic.tips(h).first?.hasPrefix("big costs more than half") == true, "costs: a tip for one dear project")
    let now = at("2026-12-18T18:00:00Z")
    check(CostLogic.age(at("2026-12-18T17:59:30Z"), now: now) == "as of the Mac just now" && CostLogic.age(at("2026-12-18T17:15:00Z"), now: now) == "as of the Mac 45 min ago"
          && CostLogic.age(at("2026-12-18T15:00:00Z"), now: now) == "as of the Mac 3 h ago" && CostLogic.age(at("2026-12-15T15:00:00Z"), now: now) == "as of the Mac 3 days ago"
          && CostLogic.age(nil, now: now) == nil, "costs: the age of the numbers")

    // MDM: hide costs (959)
    check(!ManagedConfig.read(["showCosts": false]).costs(user: true) && ManagedConfig.read([:]).costs(user: true)
          && !ManagedConfig.read(["showCosts": true]).costs(user: false) && ManagedConfig.read(["showCosts": "yes"]).problems.contains { $0.hasPrefix("showCosts") },
          "costs: the MDM can hide costs; the person can too")

    // The feed (941, 942, 945, 948, 988, 989)
    if let data = try? Data(contentsOf: URL(fileURLWithPath: fixtures + "/phonefeed-v1.json")), let feed = PhoneFeed.read(data) {
        check(feed.costs?.days30 != nil && feed.costs?.perDayUsd?.count == 14 && feed.costs?.currency == "USD" && feed.budget?.lines?.count == 2,
              "costs: the golden feed has the new parts")
    } else { check(false, "costs: the golden feed reads") }
    let old = PhoneFeed.read(Data(#"{"format":"deploy-center-phone-feed","version":1,"costs":{"builds":3,"minutes":2,"usd":1.5,"days":7},"budget":{"configured":true}}"#.utf8))
    check(old?.costs?.usd == 1.5 && old?.costs?.top == nil && old?.costs?.perDayUsd == nil && old?.budget?.lines == nil, "costs: a feed from an older Mac still reads")
    let odd = PhoneFeed.read(Data(#"{"format":"deploy-center-phone-feed","costs":{"usd":-3,"perDayUsd":[1,null,-2],"top":[{"name":"a","usd":-1}]}}"#.utf8))
    check(odd != nil && CostLogic.clean(odd?.costs?.usd) == nil && CostLogic.week(odd?.costs?.perDayUsd) == nil && CostLogic.centers(odd?.costs?.top) == [],
          "costs: negative values read but are not shown")
}
