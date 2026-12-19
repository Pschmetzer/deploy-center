// Checks for the logic points of docs/IDEEN-74-ios-ui.md, part B: the status picture, the autopilot card, health and keys.
// Called once from main.swift. Made-up names only.

import Foundation

func runUI74CardChecks() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 12, _ min: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day, hour: h, minute: min))! }
    let en = Locale(identifier: "en_GB")
    let now = d(2026, 12, 16, 15)

    // The status picture: absolute times, "Up to date", the cause in one line.
    check(StatusCardText.liveSince(d(2026, 12, 16, 14, 5), now: now, calendar: cal, locale: en) == "Live since 14:05", "ui74 cards: live since today is a time")
    let older = StatusCardText.liveSince(d(2026, 12, 14, 14, 5), now: now, calendar: cal, locale: en)
    check(older.contains("14") && older.contains("Dec") && older.contains("14:05") && !older.contains("2026"), "ui74 cards: live since another day has the date, not the year")
    check(StatusCardText.stamp(d(2025, 12, 14), now: now, calendar: cal, locale: en).contains("2025"), "ui74 cards: another year is named")
    check(StatusCardText.asOf(now, today: now, calendar: cal, locale: en) == "As of 15:00", "ui74 cards: as of")
    check(StatusCardText.pendingLine(0, building: false, failed: false) == "Up to date" && StatusCardText.pendingLine(2, building: false, failed: false) == "2 commits waiting", "ui74 cards: up to date and waiting")
    check(StatusCardText.pendingLine(nil, building: false, failed: false) == nil && StatusCardText.pendingLine(0, building: true, failed: false) == nil, "ui74 cards: no line while unknown or building")
    check(StatusCardText.cause("Missing module\nline 2", failed: true, hideNames: false) == "Missing module", "ui74 cards: cause is one line")
    check(StatusCardText.cause("x", failed: true, hideNames: true) == nil && StatusCardText.cause("x", failed: false, hideNames: false) == nil, "ui74 cards: no cause with hidden names or without a failure")
    check(StatusCardText.cause(String(repeating: "a", count: 300), failed: true, hideNames: false)?.count == 140, "ui74 cards: a long cause is cut")
    check(StatusCardText.shareLabel(name: "shop-web", state: "live") == "Share a picture of the status: shop-web, live", "ui74 cards: share label")

    // The autopilot card: age levels, live today, tiles without zeros, warnings first.
    check(AutopilotAge.level(at: now.addingTimeInterval(-600), now: now) == .fresh && AutopilotAge.level(at: now.addingTimeInterval(-3700), now: now) == .old
          && AutopilotAge.level(at: now.addingTimeInterval(-90_000), now: now) == .stale, "ui74 cards: autopilot age levels")
    check(AutopilotAge.unseen(at: now.addingTimeInterval(-2 * 86_400 - 60), mac: nil, now: now) == "Mac not seen for 2 days", "ui74 cards: Mac not seen")
    check(AutopilotAge.unseen(at: now.addingTimeInterval(-90_000), mac: "Studio", now: now) == "Studio not seen for 1 day", "ui74 cards: named Mac not seen")
    check(AutopilotAge.source(nil) == "From your Mac, " && AutopilotAge.source(" Studio ") == "From Studio, " && AutopilotAge.source("") == "From your Mac, ", "ui74 cards: source")
    var a = PhoneProject(provider: .vercel, id: "a", name: "shop-web"); a.liveAt = d(2026, 12, 16, 9)
    var b = PhoneProject(provider: .render, id: "b", name: "api"); b.liveAt = d(2026, 12, 15, 9)
    check(AutopilotFacts.liveToday([a, b, PhoneProject(provider: .vercel, id: "c", name: "docs")], now: now, calendar: cal) == 1, "ui74 cards: live today")
    let ap = DeploySnapshot.Autopilot(day: cal.startOfDay(for: now), speedOn: false, openPRs: 3, conflicts: 0, mergedToday: 0, diskFullInDays: 1, claudeLimited: true)
    check(AutopilotFacts.tiles(ap, live: 0, now: now, calendar: cal).map(\.kind) == [.openPRs], "ui74 cards: zeros left out")
    var ap2 = ap; ap2.mergedToday = 2
    let tiles = AutopilotFacts.tiles(ap2, live: 1, now: now, calendar: cal)
    check(tiles.map(\.kind) == [.openPRs, .merged, .live] && AutopilotFacts.spoken(tiles) == "3 open PRs, 2 merged today, 1 live today", "ui74 cards: tiles and their sentence")
    check(AutopilotFacts.tiles(ap2, live: 0, now: d(2026, 12, 17), calendar: cal).map(\.kind) == [.openPRs], "ui74 cards: merged today is unknown on another day")
    let w = AutopilotFacts.warnings(ap)
    check(w == [.disk(days: 1, urgent: true), .claude(until: nil)], "ui74 cards: warnings, no conflicts at 0, urgent disk")
    check(AutopilotFacts.text(.claude(until: d(2026, 12, 16, 18)), now: now, calendar: cal, locale: en) == "Claude limit reached until 18:00", "ui74 cards: Claude limit today is a time")
    check(AutopilotFacts.symbol(.claude(until: nil)) == "hourglass", "ui74 cards: Claude limit has an hourglass")
}

func runUI74HealthKeyChecks() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day, hour: h))! }
    let en = Locale(identifier: "en_GB")
    let now = d(2026, 12, 16, 12)

    // Health: the trend against a week ago, one point per day, 14 days kept.
    var pts = HealthTrend.record(70, now: d(2026, 12, 8), into: [], calendar: cal)
    pts = HealthTrend.record(75, now: d(2026, 12, 9), into: pts, calendar: cal)
    pts = HealthTrend.record(76, now: d(2026, 12, 9, 18), into: pts, calendar: cal)
    check(pts.count == 2 && pts.last?.score == 76, "ui74 health: one point per day")
    check(HealthTrend.delta(80, points: pts, now: now, calendar: cal) == 4, "ui74 health: change against a week ago")
    check(HealthTrend.delta(80, points: [HealthTrend.Point(day: d(2026, 12, 14), score: 60)], now: now, calendar: cal) == nil, "ui74 health: no trend without a week")
    check(HealthTrend.text(4) == "↑ 4 since last week" && HealthTrend.text(-2) == "↓ 2 since last week" && HealthTrend.text(0) == nil, "ui74 health: trend text")
    check(HealthTrend.record(1, now: now, into: [HealthTrend.Point(day: d(2026, 11, 1), score: 9)], calendar: cal).count == 1, "ui74 health: old points dropped")
    let v = HealthCardRules.visible(Array(1...20))
    check(v.items == [1, 2, 3] && v.more == 17 && HealthCardRules.visible([1]).more == 0, "ui74 health: three outages and how many more")
    check(HealthCardRules.fresh(["a", "b"], seen: ["a"]) == ["b"] && HealthCardRules.fresh(["a"], seen: nil).isEmpty, "ui74 health: new outages, none on the first look")
    check(HealthCardRules.allGood(score: 95, outages: 0) && !HealthCardRules.allGood(score: 95, outages: 1) && !HealthCardRules.allGood(score: nil, outages: 0), "ui74 health: all good")
    check(HealthCardRules.unreadText(3) == "3 projects without history yet" && HealthCardRules.unreadText(0) == nil, "ui74 health: projects without history")
    check(Contrast.ratio(Contrast.success, Contrast.groupedLight) >= 4.5 && Contrast.ratio(Contrast.darkSuccess, Contrast.RGB(r: 0, g: 0, b: 0)) >= 4.5, "ui74 health: grade colour on the grouped background")

    // Keys: grouped numbers, the reset time, age of the value, only hosts with a key, the end date.
    let l = KeyHealth.Limit(remaining: 4500, limit: 5000, resetAt: d(2026, 12, 16, 14), seen: now.addingTimeInterval(-180))
    check(KeyHealth.limitLine(l, now: now, calendar: cal, locale: en) == "4,500 of 5,000 left · resets 14:00", "ui74 keys: grouped numbers and reset time")
    check(KeyHealth.limitLine(KeyHealth.Limit(remaining: 1, limit: 2, resetAt: d(2026, 12, 16, 11), seen: now), now: now, calendar: cal, locale: en) == "1 of 2 left", "ui74 keys: no past reset")
    check(KeyHealth.seenText(l, now: now) == "seen 3 min ago" && abs(KeyHealth.fraction(l) - 0.9) < 0.001, "ui74 keys: seen and share")
    check(KeyHealth.hosts(github: false, vercel: true, render: false).map(\.host) == ["api.vercel.com"], "ui74 keys: only hosts with a key")
    check(KeyHealth.expiryLine(d(2027, 1, 30), now: now, calendar: cal, locale: en) == "ends in 45 days (30 Jan)", "ui74 keys: end with its date")
    check(KeyHealth.expiryLine(d(2026, 12, 17, 13), now: now, calendar: cal, locale: en).hasPrefix("ends tomorrow"), "ui74 keys: one day is tomorrow, never 1 days")
    check(KeyHealth.reminderDate(d(2027, 1, 30), now: now) == d(2027, 1, 23) && KeyHealth.reminderDate(d(2026, 12, 20), now: now) == nil, "ui74 keys: reminder a week before")
}
