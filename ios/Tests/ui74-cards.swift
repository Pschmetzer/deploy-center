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
