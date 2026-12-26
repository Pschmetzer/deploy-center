// App tests: month estimate, journal pending file, goals, report paging/JSON, deep links, whats-new betas, speech
// queue, throttle watch, cooling CSV, cleanup log, best time, recurrences, task triggers. Called from main.swift.

import AppKit

@MainActor func suite_core_d2() {
    func day(_ d: String, _ b: Double) -> Costs.Day { Costs.Day(day: d, total: b, build: b) }

    // One month estimate: so far + pace × days to come when the 1st is in the data, else pace × real days.
    let nov = (1...9).map { day(String(format: "2026-11-%02d", $0), 2) } + [day("2026-11-10", 1)]
    expect("estimate: spent + pace × rest", CostForecast.monthEstimate(nov, today: "2026-11-10") ?? -1, 59.0)
    let part = (5...9).map { day(String(format: "2026-11-%02d", $0), 3) }
    // The billing answer ends yesterday, and a day it could not read is missing: neither is free.
    expect("estimate: today is still to come", CostForecast.monthEstimate(Array(nov.prefix(9)), today: "2026-11-10") ?? -1, 60.0)
    expect("estimate: an unread day counts at the pace", CostForecast.monthEstimate(nov.filter { $0.day != "2026-11-04" }, today: "2026-11-10") ?? -1, 59.0)
    let unread = try? JSONDecoder().decode(Costs.self, from: Data(#"{"days":[],"projects":[],"missingDays":14}"#.utf8))
    expect("costs: no day read is a failed read, not $0", unread?.unread == true, true)
    expect("estimate: without the 1st, pace × days", CostForecast.monthEstimate(part, today: "2026-11-10") ?? -1, 90.0)
    expect("estimate: nothing without a whole day", CostForecast.monthEstimate([day("2026-11-10", 5)], today: "2026-11-10") == nil, true)
    expect("estimate: february", CostForecast.daysIn("2028-02-03"), 29)
    expect("budget pace uses the estimate", Store.monthPace(part, today: "2026-11-10") ?? -1, 90.0)
    expect("money: eur uses the file's rate", CostMoney.rate("EUR", prices: Data(#"{"eurPerUsd":0.5}"#.utf8)), 0.5)
    expect("money: no rate in the file is an estimate", CostMoney.isEstimated("EUR", prices: nil), true)
    expect("money: a rate in the file is no estimate", CostMoney.isEstimated("EUR", prices: Data(#"{"eurPerUsd":0.5}"#.utf8)), false)
    expect("money: usd is never an estimate", CostMoney.isEstimated("USD", prices: nil), false)
    expect("money: usd is 1", CostMoney.rate("USD", prices: nil), 1.0)

    // Journal: isVercel, pending file when the lock is busy.
    expect("journal: isVercel either spelling", [JournalEntry(platform: "Vercel", name: "a", result: "live", seconds: nil, detail: nil).isVercel,
                                                JournalEntry(platform: "vercel", name: "a", result: "live", seconds: nil, detail: nil).isVercel,
                                                JournalEntry(platform: "render", name: "a", result: "live", seconds: nil, detail: nil).isVercel], [true, true, false])
    let a = JournalEntry(platform: "vercel", name: "keep", result: "live", seconds: 5, detail: nil)
    let lockDir = Journal.url.path + ".lock"
    try? FileManager.default.createDirectory(at: Journal.dir, withIntermediateDirectories: true)
    mkdir(lockDir, 0o700)
    Journal.append(a); Journal.flush()
    expect("journal: busy lock parks the entry", FileManager.default.fileExists(atPath: Journal.pendingURL.path), true)
    expect("journal: parked entry is readable", Journal.load(limit: .max).contains { $0.name == "keep" }, true)
    rmdir(lockDir)
    Journal.append(JournalEntry(platform: "vercel", name: "next", result: "live", seconds: 5, detail: nil)); Journal.flush()
    expect("journal: next append merges the pending file", FileManager.default.fileExists(atPath: Journal.pendingURL.path), false)
    expect("journal: both are in the journal", Set(Journal.load(limit: .max).map(\.name)).isSuperset(of: ["keep", "next"]), true)
    // A lock left behind is taken away (as lib/locking.sh does), so entries do not stay in .pending for good.
    expect("journal: fresh lock is not stale", Journal.isStale(age: 5, holderAlive: nil), false)
    expect("journal: old folder lock is stale", Journal.isStale(age: 31, holderAlive: nil), true)
    expect("journal: a living holder keeps it longer", Journal.isStale(age: 120, holderAlive: true), false)
    expect("journal: a living holder loses it after six times", Journal.isStale(age: 181, holderAlive: true), true)
    expect("journal: a dead holder loses it", Journal.isStale(age: 31, holderAlive: false), true)
    expect("journal: pid in a lock file", Journal.holder("4242\n"), Int32(4242))
    expect("journal: no pid in other text", Journal.holder("x1"), nil as Int32?)
    mkdir(lockDir, 0o700)
    try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-120)], ofItemAtPath: lockDir)
    Journal.append(JournalEntry(platform: "vercel", name: "after-stale", result: "live", seconds: 5, detail: nil)); Journal.flush()
    expect("journal: stale lock taken, entry written", FileManager.default.fileExists(atPath: Journal.pendingURL.path), false)
    expect("journal: stale lock gone", FileManager.default.fileExists(atPath: lockDir), false)
    expect("journal: entry after a stale lock", Journal.load(limit: .max).contains { $0.name == "after-stale" }, true)
    mkdir(lockDir, 0o700)
    Journal.clearStaleLock(lockDir)
    expect("journal: a fresh lock stays", FileManager.default.fileExists(atPath: lockDir), true)
    rmdir(lockDir)

    // Goals.
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let wed = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))!
    func at(_ daysAgo: Double, _ r: String) -> JournalEntry { JournalEntry(at: wed.addingTimeInterval(-daysAgo * 86400), platform: "vercel", name: "p", result: r, seconds: nil, detail: nil) }
    let gl = [at(30, "live"), at(8, "live"), at(9, "live"), at(1, "failed"), at(0.5, "failed")]
    let sunUS: Calendar = { var c = cal; c.firstWeekday = 1; return c }()
    expect("goal: the week starts on Monday in every region", WeekGoals.mondayStart(wed, calendar: sunUS), cal.date(from: DateComponents(year: 2026, month: 12, day: 7)))
    expect("goal: failed this week", WeekGoals.failedThisWeek(gl, now: wed, calendar: cal), 2)
    expect("goal: streak of clean weeks", WeekGoals.cleanStreak(gl, maxFailed: 0, now: wed, calendar: cal) >= 1, true)
    expect("goal: streak stops at a bad week", WeekGoals.cleanStreak([at(30, "live"), at(8, "failed"), at(9, "failed")], maxFailed: 0, now: wed, calendar: cal), 0)
    expect("compare: duration through Journal.duration", Journal.duration(125), "2:05")

    // Report: JSON, paging, spans.
    var rep = PeriodReport(); rep.days = 90; rep.deploys = 3
    rep.projects = [PeriodReport.Project(platform: "vercel", name: "shop", deploys: 3, failed: 1, seconds: 120)]
    let obj = try? JSONSerialization.jsonObject(with: rep.json()) as? [String: Any]
    expect("report json: days and projects", "\(obj?["days"] ?? "-") \((obj?["projects"] as? [Any])?.count ?? -1)", "90 1")
    expect("report: file stems", [7, 30, 90, 14].map { PeriodReport.stem(days: $0) }, ["week", "month", "quarter", "14-days"])
    expect("pdf: pages of A4", [PDFPaging.pageCount(contentHeight: 100), PDFPaging.pageCount(contentHeight: 842), PDFPaging.pageCount(contentHeight: 843)], [1, 1, 2])
    var rows = [Bool](repeating: false, count: 250); rows[90] = true
    expect("pdf: a page ends at a blank row", PDFPaging.starts(height: 250, page: 100, blank: rows), [0, 90, 190])
    expect("pdf: first page shows the top", PDFPaging.shift(page: 0, contentHeight: 1000), CGFloat(-158))
    expect("pdf: second page pulls the content up", PDFPaging.shift(page: 1, contentHeight: 1000), CGFloat(684))

    // Health: course and CI.
    expect("health: ci from red repos", HealthScore.ciStates(items: [("vercel", "a", "Me/App"), ("vercel", "b", nil)], redRepos: ["me/app"]), ["vercel/a": "red"])
    expect("health: history has one value per week", HealthScore.history(platform: "vercel", name: "p", entries: gl, now: wed, weeks: 4).count, 4)

    // Journal row menu.
    let live = JournalEntry(platform: "vercel", name: "p", result: "live", seconds: nil, detail: nil)
    let skipped = JournalEntry(platform: "vercel", name: "p", result: "skipped", seconds: nil, detail: nil)
    let acts = JournalRowActions(redeploy: { _ in }, rollback: { _ in }, url: { _ in URL(string: "https://example.com") }, diff: { _ in nil })
    let now = JournalRowActions.serving([live, skipped])
    expect("row menu: live offers deploy, rollback, site", acts.entries(for: live, serving: now).map(\.kind.rawValue), ["redeploy", "rollback", "openURL"])
    expect("row menu: skipped offers only the site", acts.entries(for: skipped, serving: now).map(\.kind.rawValue), ["openURL"])
    expect("row menu: nothing wired, nothing shown", JournalRowActions().entries(for: live, serving: now).count, 0)
    // A project that is gone, cannot be deployed or is watched only: deploy and rollback are greyed out with the reason.
    let idle = item()
    let fixed = Item(id: "app", name: "app", detail: "", platform: .vercel, deployable: false, auto: false, note: nil, link: nil)
    var running = idle; running.state = .running("building")
    expect("row menu: a deployable project is not blocked", JournalRowActions.blockedReason(idle, observer: false) == nil, true)
    expect("row menu: removed, not deployable, running, observer are blocked",
           [JournalRowActions.blockedReason(nil, observer: false), JournalRowActions.blockedReason(fixed, observer: false),
            JournalRowActions.blockedReason(running, observer: false), JournalRowActions.blockedReason(idle, observer: true)].map { $0 != nil }, [true, true, true, true])
    var watching = acts; watching.blocked = { _ in "why" }
    expect("row menu: the reason is on deploy and rollback only", watching.entries(for: live, serving: now).map { $0.blocked ?? "-" }, ["why", "why", "-"])
    func menuEntry(_ t: Double, _ result: String, _ platform: String = "vercel") -> JournalEntry {
        JournalEntry(at: Date(timeIntervalSince1970: t), platform: platform, name: "p", result: result, seconds: nil, detail: nil)
    }
    let old = menuEntry(1, "live", "Vercel"), newer = menuEntry(2, "forced"), failedLater = menuEntry(3, "failed")
    expect("row menu: rollback only on what is live now", JournalRowActions.serving([old, newer, failedLater]), [newer.id])
    expect("row menu: an older live entry has no rollback", acts.entries(for: old, serving: [newer.id]).map(\.kind.rawValue), ["redeploy", "openURL"])
    expect("row menu: nothing to roll back after a rollback", JournalRowActions.serving([old, menuEntry(4, "rollback")]), [])

    // Deep links.
    func p(_ s: String) -> String { DeepLink.panel(URL(string: s)!).map { "\($0)" } ?? "none" }
    expect("link: disk", p("deploycenter://disk"), "disk")
    expect("link: report days", p("deploycenter://report?days=7"), "report(days: Optional(7))")
    expect("link: report bad days", p("deploycenter://report?days=9999"), "report(days: nil)")
    expect("link: journal project", p("deploycenter://journal?project=shop"), "journal(project: Optional(\"shop\"))")
    expect("link: costs and sessions", [p("deploycenter://costs"), p("deploycenter://sessions")], ["costs", "sessions"])
    expect("link: deploy is not a panel", p("deploycenter://deploy?project=a"), "none")
    expect("link: report settings", [DeepLink.reportSettings(days: 30).choice, DeepLink.reportSettings(days: 12).choice, DeepLink.reportSettings(days: 12).custom], [30, 0, 12])

    // What's new: betas, three versions.
    expect("whatsnew: beta reads as its release", WhatsNew.parts("1.2.3-beta.4") ?? [], [1, 2, 3])
    expect("whatsnew: beta is older than its release", [WhatsNew.newer("1.2.3", than: "1.2.3-beta.1"), WhatsNew.newer("1.2.3-beta.1", than: "1.2.3")], [true, false])
    expect("whatsnew: beta is newer than the version before", WhatsNew.newer("1.2.3-beta.1", than: "1.2.2"), true)
    let secs = (1...6).map { WhatsNew.Section(version: "1.0.\($0)", date: nil, lines: []) }
    expect("whatsnew: only the last three", WhatsNew.between(secs, seen: "1.0.0", running: "1.0.6").map(\.version), ["1.0.6", "1.0.5", "1.0.4"])

    // Quiet digest on wake.
    let q = QuietHours(from: 22, to: 7)
    let noon = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))!
    let night = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 23))!
    expect("digest: caught up after the quiet hours", QuietDigest.catchUp(held: ["1|x"], quiet: q, now: noon, calendar: cal), true)
    expect("digest: not while quiet", QuietDigest.catchUp(held: ["1|x"], quiet: q, now: night, calendar: cal), false)
    expect("digest: nothing held", QuietDigest.catchUp(held: [], quiet: q, now: noon, calendar: cal), false)
    let dueAt = noon.timeIntervalSince1970 - 3600
    expect("digest: due while awake, slept later: not again", QuietDigest.catchUp(held: ["1|x"], quiet: q, due: dueAt, sleptAt: dueAt + 60, now: noon, calendar: cal), false)
    expect("digest: due in sleep: made up", QuietDigest.catchUp(held: ["1|x"], quiet: q, due: dueAt, sleptAt: dueAt - 60, now: noon, calendar: cal), true)

    // Speech queue.
    var sq = SpeechQueue(); sq.limit = 3
    sq.push("low1", .low); sq.push("norm", .normal); sq.push("fail", .high); sq.push("low2", .low)
    expect("speech: failure first, low dropped when full", sq.items.map(\.text), ["fail", "norm", "low1"])
    expect("speech: same text is not queued twice", { var s2 = sq; s2.push("norm", .normal); return s2.items.count }(), 3)
    expect("speech: only a failure interrupts a lower line", [SpeechQueue.interrupts(.high, current: .low), SpeechQueue.interrupts(.normal, current: .low), SpeechQueue.interrupts(.high, current: .high)], [true, false, false])

    // Throttle watch.
    var tw = ThrottleWatch(); let t0 = Date()
    expect("throttle: nothing at once", tw.observe(.serious, now: t0) == nil, true)
    expect("throttle: nothing after 4 min", tw.observe(.critical, now: t0.addingTimeInterval(240)) == nil, true)
    expect("throttle: message after 5 min", tw.observe(.serious, now: t0.addingTimeInterval(301)) != nil, true)
    expect("throttle: told only once", tw.observe(.serious, now: t0.addingTimeInterval(400)) == nil, true)
    expect("throttle: a break starts over", { _ = tw.observe(.nominal, now: t0.addingTimeInterval(500)); return tw.observe(.serious, now: t0.addingTimeInterval(520)) == nil }(), true)

    // Cooling CSV.
    let cs = [CoolingSample(t: 1_700_000_060, c: 61.25, fan: 2100, st: 1, lpc: 0.8, pad: true), CoolingSample(t: 1_700_000_000, c: nil, fan: nil, st: 0, lpc: nil, pad: false)]
    let csv = CoolingExport.csv(cs).split(separator: "\n").map(String.init)
    expect("cooling csv: header and sorted rows", [csv[0], csv[1], csv[2]], ["time,cpu_celsius,fan_rpm,thermal_state,load_per_core,pad_on,room_celsius,place", "2023-11-14T22:13:20Z,,,0,,0,,", "2023-11-14T22:14:20Z,61.2,2100,1,0.80,1,,"])

    // Cleanup log and weekly growth.
    let ce = [CleanupEntry(at: noon, id: "caches", kb: 1_048_576), CleanupEntry(at: noon.addingTimeInterval(-40 * 86400), id: "docker", kb: 500)]
    expect("cleanup: monthly sums, newest first", CleanupLog.monthly(ce, calendar: cal).map { "\($0.month) \($0.kb)" }, ["2026-12 1048576", "2026-10 500"])
    expect("cleanup: month line only for this month", CleanupLog.monthLine([ce[1]], now: noon, calendar: cal) == nil, true)
    let snaps = [DiskWeekly.Snapshot(t: Int(noon.addingTimeInterval(-7 * 86400).timeIntervalSince1970), kb: ["caches": 1000, "docker": 5_000_000])]
    let grew = DiskWeekly.changes(now: ["caches": 1010, "docker": 7_000_000, "new": 200_000], snapshots: snaps, at: noon) ?? []
    expect("disk weekly: growth, noise left out, biggest first", grew.map { "\($0.id) \($0.delta)" }, ["docker 2000000", "new 200000"])
    let late = DiskWeekly.adding(["caches": 0, "docker": 1], skipped: ["caches"], to: [], now: noon.addingTimeInterval(-7 * 86400))
    expect("disk weekly: a timed-out category is no growth", (DiskWeekly.changes(now: ["caches": 900_000], snapshots: late, at: noon) ?? []).isEmpty, true)
    expect("disk weekly: no week-old snapshot, no comparison",DiskWeekly.changes(now: ["a": 1], snapshots: [], at: noon) == nil, true)

    // Best time to deploy.
    var hist: [JournalEntry] = []
    for i in 0..<12 { hist.append(JournalEntry(at: cal.date(from: DateComponents(year: 2026, month: 12, day: 1 + i % 5, hour: 10))!, platform: "vercel", name: "p", result: "live", seconds: nil, detail: nil)) }
    for i in 0..<8 { hist.append(JournalEntry(at: cal.date(from: DateComponents(year: 2026, month: 12, day: 1 + i % 5, hour: 17))!, platform: "vercel", name: "p", result: i < 4 ? "failed" : "live", seconds: nil, detail: nil)) }
    let line = DeployAdvice.bestTimeLine(hist, now: noon, calendar: cal)
    expect("advice: names the best hour", line?.contains("10:00") ?? line?.contains("10 Uhr") ?? false, true)
    expect("advice: thin data gives nothing", DeployAdvice.bestTimeLine(Array(hist.prefix(5)), now: noon, calendar: cal) == nil, true)

    // Weekday hint: a day that fails twice as often as the rest, thin data gives nothing.
    var wk: [JournalEntry] = []
    for d in 1...5 { for i in 0..<6 { wk.append(JournalEntry(at: cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: 9 + i))!, platform: "vercel", name: "p", result: d == 4 && i < 3 ? "failed" : "live", seconds: nil, detail: nil)) } }
    let wl = DeployAdvice.weekdayLine(wk, calendar: cal, locale: Locale(identifier: "en"))
    expect("weekday hint: names the day that fails most", wl?.contains(cal.weekdaySymbols[cal.component(.weekday, from: cal.date(from: DateComponents(year: 2026, month: 12, day: 4))!) - 1]) ?? false, true)
    expect("weekday hint: thin data gives nothing", DeployAdvice.weekdayLine(Array(wk.prefix(10)), calendar: cal, locale: Locale(identifier: "en")) == nil, true)
    expect("weekday hint: even failures give nothing", DeployAdvice.weekdayLine(wk.map { JournalEntry(at: $0.at, platform: "vercel", name: "p", result: "live", seconds: nil, detail: nil) }, calendar: cal, locale: Locale(identifier: "en")) == nil, true)

    // Same cause again.
    func f(_ d: Double, _ cause: String) -> JournalEntry { JournalEntry(at: wed.addingTimeInterval(-d * 86400), platform: "vercel", name: "p", result: "failed", seconds: nil, detail: cause) }
    let rs = JournalStats.recurrences([f(4, "Module not found: x 12"), f(3, "Module not found: x 77"), f(2, "Other"), f(1, "Module not found: x 5")])
    expect("recurrence: counts per project and cause", rs.values.sorted(), [1, 1, 2, 3])
    expect("recurrence: words from the third time", [JournalStats.recurrenceText(2) == nil, JournalStats.recurrenceText(4) != nil], [true, true])
    expect("R37: English ordinals", [1, 2, 3, 4, 11, 12, 13, 21, 22, 23, 111].map(JournalStats.ordinal),
           ["1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "22nd", "23rd", "111th"])
    expect("R37: one PR merged is singular", DoneTodayText.merged(1), L("1 PR merged", "1 PR gemergt"))
    let claude = (try? JSONDecoder().decode([DesktopSessionsSnapshot.ClaudeAccount].self, from: Data(#"[{"id":"a","label":"Work","active":true},{"id":"b","label":"Home","active":false}]"#.utf8))) ?? []
    expect("done today: another account is named, the signed-in and an unknown one open",
           ["a", "b", "c"].map { DesktopSessionsText.accountToSwitchTo($0, in: claude) ?? "open" }, ["open", "Home", "open"])

    // Task triggers.
    let tasks: [(id: String, repo: String, on: Bool)] = [("a", "Me/App", true), ("b", "me/other", true), ("c", "me/app", false)]
    expect("trigger: same repo, switched on", TaskTriggers.due(tasks: tasks, failedRepo: "me/app", enabled: ["a", "b", "c"], last: [:], now: wed), ["a"])
    expect("trigger: not switched on in the app", TaskTriggers.due(tasks: tasks, failedRepo: "me/app", enabled: [], last: [:], now: wed), [])
    expect("trigger: cooldown", TaskTriggers.due(tasks: tasks, failedRepo: "me/app", enabled: ["a"], last: ["a": wed.timeIntervalSince1970 - 3600], now: wed), [])
    expect("trigger: no repo no trigger", TaskTriggers.due(tasks: tasks, failedRepo: nil, enabled: ["a"], last: [:], now: wed), [])
    let fri = TaskPresets.fridayAfternoon(TaskSchedule(kind: "daily", at: "02:00", date: nil, minute: nil, days: [1, 2]))
    expect("preset: friday 16:00", "\(fri.kind) \(fri.at ?? "") \(fri.days ?? [])", "weekly 16:00 [5]")
}
