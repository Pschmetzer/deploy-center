// IDEEN-33 welle2: day line, PRs of the week, why expensive, bundled delivery.

import Foundation

func suite_ui_c33_money() {
    let now = Date(timeIntervalSince1970: 86_400 * 200 + 43_200)
    var a = JournalEntry(at: now, platform: "vercel", name: "shop", result: "live", seconds: nil, detail: nil)
    a.prs = [ShippedPR(n: 1, title: "one"), ShippedPR(n: 2, title: "two"), ShippedPR(n: 3, title: "three")]
    var b = JournalEntry(at: now.addingTimeInterval(-3600), platform: "vercel", name: "shop", result: "failed", seconds: nil, detail: nil)
    b.prs = [ShippedPR(n: 9, title: "x")]
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let marks = DayLine.marks([a, b], calendar: cal)
    expect("day line: by time of day, failed marked", "\(marks.map(\.failed)) \(marks.last?.position == 0.5)", "[true, false] true")
    expect("week card: only what went live", "\(WeekCardData.prsLive([a, b], now: now))", "3")
    let bundle = CostExtras.bundled([a, b], now: now)
    expect("bundled: PRs and the builds that took them", "\(bundle?.prs ?? 0) \(bundle?.builds ?? 0)", "3 1")
    expect("why expensive: nothing without a build", "\(CostExtras.why(builds: 0, minutes: 3) == nil) \(CostExtras.why(builds: 2, minutes: nil) != nil)", "true true")
    expect("month rest: days after today", CostExtras.rest(today: "2026-12-29", daysInMonth: 31).joined(separator: ","), "2026-12-30,2026-12-31")
    var c = a; c.repo = "acme/shop"
    expect("report owners: from the repo, filtered", "\(ReportOwners.all([a, c])) \(ReportOwners.filter([a, c], owner: "acme").count)", "[\"acme\"] 1")
    let due = ReportAuto.due(weekly: true, monthly: true, done: { _ in nil }, now: now, calendar: cal)
    expect("auto report: week and month, once", "\(due.map(\.days)) \(ReportAuto.due(weekly: true, monthly: false, done: { _ in due.first?.stamp }, now: now, calendar: cal).count)", "[7, 30] 0")
    expect("auto report: the whole period before", "\(due.map { $0.name })", "[\"deploy-report-week-1970-W29.pdf\", \"deploy-report-month-1970-06.pdf\"]")
    expect("auto report: ends at Monday and the 1st", "\(due.map { cal.component(.day, from: $0.end) })", "[20, 1]")
}
