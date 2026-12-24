// Checks for the logic points of docs/IDEEN-74-ios-ui.md, part B: the status picture, the autopilot card, health and keys.
// Called once from main.swift. Made-up names only.

import Foundation

func runUI74CardChecks() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 12, _ min: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day, hour: h, minute: min))! }
    let en = Locale(identifier: "en_GB")
    let now = d(2026, 12, 16, 15)

    // How busy the paired Mac is: the sentence, the shape, and what is not known or old.
    typealias Mac = DeploySnapshot.MacState
    let en2 = Words(german: false), de2 = Words(german: true)
    let red = Mac(level: "red", waitingChecks: 4).sent(now.addingTimeInterval(-300))
    check(red.line(en2, now: now) == "Mac is red, 4 checks waiting" && red.line(de2, now: now) == "Mac ist rot, 4 Checks warten", "mac state: red with waiting checks")
    check(red.symbol(now) == "square.fill" && red.age(en2, now: now) == "5 min ago", "mac state: shape and age")
    check(Mac(level: "green", waitingChecks: 1, at: now).line(en2, now: now) == "Mac is green, 1 check waiting", "mac state: one check is singular")
    check(Mac(level: "yellow", waitingChecks: 0, at: now).line(en2, now: now) == "Mac is yellow" && Mac(level: "yellow", at: now).waiting(en2, now: now) == nil, "mac state: none waiting or unknown says nothing")
    let old = red.sent(now.addingTimeInterval(-2 * 3600))
    check(old.line(en2, now: now) == "Mac not heard from" && old.levelNow(now) == nil && old.symbol(now) == "circle" && old.age(en2, now: now) == "2 h ago", "mac state: an old state is not now")
    check(Mac(level: "purple", at: now).line(en2, now: now) == "Mac load unknown", "mac state: a level of a newer Mac is unknown")
    check(!Mac(level: "red").fresh(at: now) && Mac(level: "red").age(en2, now: now) == nil, "mac state: without a time nothing is now")
    // An item of an older Mac has no such part; a new one survives the way over the link.
    let link = PhoneLink.AutopilotState(at: d(2026, 12, 16, 14), autopilot: .init(day: d(2026, 12, 16, 0), mac: Mac(level: "red", waitingChecks: 4)), mac: "Studio")
    let back = (try? DeploySnapshot.encoder.encode(link)).flatMap { try? DeploySnapshot.decoder.decode(PhoneLink.AutopilotState.self, from: $0) }
    check(back == link && back?.autopilot.mac?.waitingChecks == 4, "mac state: over the link and back")
    let older2 = try? DeploySnapshot.decoder.decode(DeploySnapshot.Autopilot.self, from: Data(#"{"day":"2026-12-16T00:00:00Z","openPRs":3}"#.utf8))
    check(older2?.openPRs == 3 && older2?.mac == nil, "mac state: an older Mac sends none")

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
    check([80, 50, 49].map(HealthCardRules.icon) == ["heart.fill", "heart", "heart.slash"] && HealthCardRules.word(80) == "good" && HealthCardRules.word(49) == "poor", "ui74 health: word and heart share the steps")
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

func runUI74EnvChecks() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func n(_ name: String, _ t: [String], _ daysAgo: Double?) -> EnvName { EnvName(name: name, targets: t, changed: daysAgo.map { now.addingTimeInterval(-$0 * 86_400) }) }
    let names = [n("NEXT_PUBLIC_API_BASE", ["production", "preview"], 40), n("NEXT_PUBLIC_ANALYTICS_ID", ["production"], 2), n("DATABASE_URL", ["production", "preview"], nil),
                 n("DATABASE_POOL", ["preview"], 10), n("SECRET", [], 1), n("PAYMENT_KEY", ["production"], 3)]
    check(EnvList.search(names, "next").count == 2 && EnvList.search(names, " ").count == 6, "ui74 env: search in any case")
    check(EnvList.sorted(names, by: .changed).map(\.name).prefix(3) == ["SECRET", "NEXT_PUBLIC_ANALYTICS_ID", "PAYMENT_KEY"] && EnvList.sorted(names, by: .changed).last?.name == "DATABASE_URL", "ui74 env: newest change first, unknown last")
    check(EnvList.prefix("NEXT_PUBLIC_API_BASE") == "NEXT_PUBLIC_" && EnvList.prefix("DATABASE_URL") == "DATABASE_" && EnvList.prefix("SECRET") == nil && EnvList.prefix("_X") == nil, "ui74 env: prefixes")
    let byPrefix = EnvList.groups(names, by: .prefix)
    check(byPrefix.map(\.title) == ["DATABASE_…", "NEXT_PUBLIC_…", "Other"] && byPrefix.last?.names.count == 2, "ui74 env: groups by prefix, single ones in Other")
    let byTarget = EnvList.groups(names, by: .target)
    check(byTarget.map(\.title) == ["Production", "Preview", "All deploys"] && byTarget.first?.names.count == 4, "ui74 env: groups by target")
    check(EnvList.spoken("DATABASE_URL") == "DATABASE URL" && EnvList.targetsText(names[4]) == "all deploys" && EnvList.targetsText(names[0]) == "Production, Preview", "ui74 env: spoken name and targets")
    check(EnvList.fresh(names[1], now: now) && !EnvList.fresh(names[0], now: now) && !EnvList.fresh(names[2], now: now), "ui74 env: fresh changes")
    let recs = [DeployRecord(id: "3", state: "ERROR", at: now.addingTimeInterval(-3600)), DeployRecord(id: "2", state: "READY", at: now.addingTimeInterval(-5 * 86_400), finishedAt: now.addingTimeInterval(-5 * 86_400 + 60))]
    check(EnvList.changedAfterLastGood(names, records: recs).sorted() == ["NEXT_PUBLIC_ANALYTICS_ID", "PAYMENT_KEY", "SECRET"], "ui74 env: changed after the last good deploy")
    check(EnvList.changedAfterLastGood(names, records: Array(recs.dropFirst())).isEmpty, "ui74 env: no cause while the newest deploy is good")
    let share = EnvList.shareText(project: "shop-web", [names[2], names[4]])
    check(share.contains("- DATABASE_URL (Production, Preview)") && share.contains("- SECRET\n") == false && share.hasSuffix("- SECRET"), "ui74 env: share names and targets only")
    let c = EnvList.compare([names[0], names[2]], [names[2], names[3]])
    check(c.onlyHere == ["NEXT_PUBLIC_API_BASE"] && c.onlyThere == ["DATABASE_POOL"], "ui74 env: compare two projects")
    var a = PhoneProject(provider: .vercel, id: "a", name: "shop-web"); a.repo = "acme/shop"
    var b = PhoneProject(provider: .render, id: "b", name: "shop-api"); b.repo = "Acme/Shop"
    check(EnvList.compareCandidates(a, in: [a, b, PhoneProject(provider: .vercel, id: "c", name: "docs")]).map(\.key) == [b.key], "ui74 env: compare with the same repository")
    check(EnvList.editURL(b)?.absoluteString == "https://dashboard.render.com/web/b/env", "ui74 env: Render's variables page")
    let ud = UserDefaults(suiteName: "ui74-env-\(UUID().uuidString)")!
    EnvNameCache.save(names, for: "Vercel/a", now: now, ud)
    check(EnvNameCache.get("Vercel/a", ud)?.names == names && EnvNameCache.get("Vercel/a", ud)?.at == now && EnvNameCache.get("x", ud) == nil, "ui74 env: names kept for offline")
    check(DemoData.envNames(a, now: now).count >= 5 && DemoData.envNames(b).allSatisfy { $0.targets.isEmpty }, "ui74 env: demo names")
}

func runUI74RecentChecks() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    func d(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! }
    let en = Locale(identifier: "en_GB")
    let now = d(16, 18)
    let web = DeployTimeline.Source(key: "Vercel/a", name: "shop-web", records: [
        DeployRecord(id: "2", state: "ERROR", at: d(16, 14, 5), finishedAt: d(16, 14, 7), sha: "abcdef123456", title: "Fix login"),
        DeployRecord(id: "1", state: "READY", at: d(15, 9), finishedAt: d(15, 9, 2), sha: "123456abcdef", title: "Add cart", current: true)], provider: .vercel)
    let api = DeployTimeline.Source(key: "Render/b", name: "shop-api", records: [DeployRecord(id: "3", state: "live", at: d(14, 10), title: "Login fix")], provider: .render)
    let failedOnly = RecentDeploys.narrow([web, api], filter: .failed, search: "")
    check(failedOnly.flatMap(\.records).map(\.id) == ["2"], "ui74 recent: failed filter")
    check(RecentDeploys.narrow([web, api], filter: .live, search: "").flatMap(\.records).map(\.id) == ["1", "3"], "ui74 recent: went-live filter")
    check(RecentDeploys.narrow([web, api], filter: .all, search: "login").flatMap(\.records).map(\.id) == ["2", "3"], "ui74 recent: search in commit titles")
    check(RecentDeploys.narrow([web, api], filter: .all, search: "API").flatMap(\.records).map(\.id) == ["3"], "ui74 recent: search in project names")
    check(!RecentDeploys.glanceWorthShowing(live: 0, failed: 0, waiting: 0) && RecentDeploys.glanceWorthShowing(live: 0, failed: 1, waiting: 0), "ui74 recent: overview only with something in it")
    let days = DeployTimeline.build([web, api], now: now, calendar: cal)
    check(RecentDeploys.dayTitle(days[0], calendar: cal, locale: en) == "Today · 1 deploy · 1 failed" && RecentDeploys.dayTitle(days[1], calendar: cal, locale: en) == "Yesterday · 1 deploy", "ui74 recent: day titles with counts")
    let older = RecentDeploys.dayTitle(days[2], calendar: cal, locale: en)
    check(older.contains("Mon") && older.contains("14") && older.contains("Dec") && !older.contains("2026"), "ui74 recent: short date without the year")
    check(RecentDeploys.duration(web.records[0]) == "2 min" && RecentDeploys.duration(api.records[0]) == nil, "ui74 recent: build time")
    check(RecentDeploys.shortSha(web.records[0]) == "abcdef1", "ui74 recent: short SHA")
    check(RecentDeploys.spoken(name: "shop-web", web.records[1], at: d(15, 9), calendar: cal, locale: en) == "shop-web went live at 09:00: Add cart, live now", "ui74 recent: spoken success")
    check(RecentDeploys.spoken(name: "shop-web", web.records[0], at: d(16, 14, 5), calendar: cal, locale: en) == "shop-web failed at 14:05: Fix login", "ui74 recent: spoken failure")
    check(RecentDeploys.unreadText([]) == nil && RecentDeploys.unreadText(["a", "b", "c", "d", "e"]) == "Could not read a, b, c +2: the list may be incomplete.", "ui74 recent: names that were not read")
    check(RecentDeploys.chips(["a", "b", "c", "d", "e", "f", "g"]).names.count == 5 && RecentDeploys.chips(["a", "b", "c", "d", "e", "f", "g"]).more == 2, "ui74 recent: at most five waiting names")
    let text = RecentDeploys.shareText(days, calendar: cal, locale: en)
    check(text.contains("- shop-web · build failed · 14:05") && !text.contains("Fix login") && text.hasPrefix("Today"), "ui74 recent: share text without commit text")
}
