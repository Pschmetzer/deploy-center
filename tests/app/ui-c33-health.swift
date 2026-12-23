// IDEEN-33 welle2: site history, certificates, JSON rule, morning card, end of day.

import Foundation

func suite_ui_c33_health() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let checks = [SiteLog.Check(t: now.timeIntervalSince1970 - 100, ok: false, code: 500, ms: 40),
                  SiteLog.Check(t: now.timeIntervalSince1970 - 7_300, ok: true)]
    let hours = SiteHistory.hours(checks, now: now)
    expect("site hours: 24, newest broken, two hours ago fine", "\(hours.count) \(hours[23].up == false) \(hours[21].up == true) \(hours[0].up == nil)", "24 true true true")
    expect("site hours: the broken answer is named", hours[23].detail, "HTTP 500, 40 ms")
    expect("certificates: within 30 days, soonest first",
           SiteHistory.endingSoon(["b": now.timeIntervalSince1970 + 20 * 86_400, "a": now.timeIntervalSince1970 + 2 * 86_400,
                                   "c": now.timeIntervalSince1970 + 90 * 86_400], now: now).map(\.key).joined(separator: ","), "a,b")
    let rule = SiteHistory.jsonRule("status == ok")
    expect("json rule: parsed, plain text is not one", "\(rule?.path ?? []) \(rule?.want ?? "-") \(SiteHistory.jsonRule("Welcome") == nil)", "[\"status\"] ok true")
    expect("json rule: holds",
           "\(SiteHistory.jsonHolds("{\"status\":\"OK\"}", path: ["status"], want: "ok")) \(SiteHistory.jsonHolds("{\"a\":{\"up\":true}}", path: ["a", "up"], want: "true")) \(SiteHistory.jsonHolds("<html>", path: ["status"], want: "ok"))",
           "true true false")
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let morning = Date(timeIntervalSince1970: 86_400 * 100 + 8 * 3600), run = morning.timeIntervalSince1970 - 5 * 3600
    expect("morning card: once per run, not at night's old run",
           "\(NightlyCard.due(lastRun: run, seen: 0, now: morning, calendar: cal)) \(NightlyCard.due(lastRun: run, seen: run, now: morning, calendar: cal)) \(NightlyCard.due(lastRun: run - 86_400, seen: 0, now: morning, calendar: cal))",
           "true false false")
    let night = try? JSONDecoder().decode(NightlyReport.self, from: Data(#"{"scheduled":true,"lastRun":5,"repos":[{"repo":"acme/shop","at":5,"newFindings":1},{"repo":"acme/old","at":2,"newFindings":4}]}"#.utf8))
    expect("morning card: only what the last run checked, one finding in the singular",
           night.map { NightlyCard.lines($0) } ?? [], ["acme/shop: " + L("1 new finding", "1 neuer Fund")])
    expect("freed memory: only when worth saying", "\(MemoryNow.freedText(before: 1000, after: 1050) == nil) \(MemoryNow.freedText(before: 1000, after: 3200) != nil)", "true true")
    expect("site pictures: a safe file name", SiteShot.fileName("vercel/shop a"), "vercel_shop_a")
}
