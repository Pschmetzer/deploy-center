// The top bar shows less when all is well (HeaderRules.swift).
import Foundation

func suite_header_rules() {
    expect("header: disk pill hidden with room", HeaderRules.diskPillVisible(freeGB: 200, ok: true, busy: false), false)
    expect("header: disk pill shown under 50 GB", HeaderRules.diskPillVisible(freeGB: 45, ok: true, busy: false), true)
    expect("header: disk pill shown when low", HeaderRules.diskPillVisible(freeGB: 80, ok: false, busy: false), true)
    expect("header: disk pill shown while freeing", HeaderRules.diskPillVisible(freeGB: 200, ok: true, busy: true), true)
    expect("header: disk pill shown when unknown", HeaderRules.diskPillVisible(freeGB: nil, ok: true, busy: false), true)
    expect("header: awake only when on", "\(HeaderRules.awakePillVisible(on: true)) \(HeaderRules.awakePillVisible(on: false))", "true false")
    expect("header: stamp fresh", HeaderRules.stampAge(minutes: 3, refreshMinutes: 1) == .fresh, true)
    expect("header: stamp yellow after 5 min", HeaderRules.stampAge(minutes: 6, refreshMinutes: 5) == .aging, true)
    expect("header: stamp red after twice the interval", HeaderRules.stampAge(minutes: 11, refreshMinutes: 5) == .old, true)
    expect("header: failure alarm", "\(HeaderRules.failureAlarm(all: 273, failed: 210)) \(HeaderRules.failureAlarm(all: 3, failed: 3)) \(HeaderRules.failureAlarm(all: 20, failed: 2))", "true false false")
    expect("header: load text", HeaderRules.loadText(load: 3.25, freePct: nil).hasPrefix("· " + L("load ", "Last ")), true)
    expect("header: load text with RAM", HeaderRules.loadText(load: 1, freePct: 41.2).contains("41"), true)
    let ms = [Store.Message(date: Date(), text: "a failed\nmore", ok: false), Store.Message(date: Date(), text: "fine", ok: true)]
    expect("header: failure list", HeaderRules.failureList(ms, since: .distantPast).contains("• a failed"), true)
    expect("header: failure list empty", HeaderRules.failureList(ms, since: Date().addingTimeInterval(60)), "")
    expect("header: thousands mark", uiInt(1234), isGerman ? "1.234" : "1,234")
    let sp = try? JSONDecoder().decode(SpeedStatus.self, from: Data(#"{"backlog":5,"mergedLastHour":2,"lastRound":{"failed":3}}"#.utf8))
    expect("speed: stuck count in the badge", sp.map { SpeedText.badge($0).contains(L("3 stuck", "3 hängen")) } ?? false, true)
    let sq = try? JSONDecoder().decode(SpeedStatus.self, from: Data(#"{"backlog":5,"mergedLastHour":2}"#.utf8))
    expect("speed: no stuck count without failures", sq.map { !SpeedText.badge($0).contains(L("stuck", "hängen")) } ?? false, true)
    // Today's figures count builds only: PR merges and refused double starts are not failed builds (JournalStats.swift).
    let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
    func je(_ m: Int, _ p: String, _ n: String, _ r: String, _ sha: String? = nil, _ d: String? = nil) -> JournalEntry {
        JournalEntry(at: noon.addingTimeInterval(Double(m) * 60), platform: p, name: n, result: r, seconds: nil, detail: d, sha: sha)
    }
    let day = [je(1, "vercel", "alpha-site", "failed", "aaa"), je(2, "vercel", "alpha-site", "failed", "aaa"),
               je(3, "vercel", "alpha-site", "failed", "aaa"), je(4, "render", "beta-api", "failed", "bbb"),
               je(5, "render", "beta-api", "failed", "ccc"), je(6, "vercel", "gamma-web", "failed", "ddd"),
               je(7, "vercel", "gamma-web", "live", "ddd"), je(8, "vercel", "delta-app", "live", "eee"),
               je(9, "vercel", "alpha-site", "failed", nil, "alpha-site is being started already (try again in 40 s)"),
               je(10, "github", "example/shop#12", "failed"), je(11, "github", "example/shop#12", "failed"),
               je(12, "github", "example/shop#13", "failed"), je(13, "github", "example/shop#13", "merged"),
               je(14, "github", "example/docs#4", "failed")]
    let ts = JournalStats.todaySummary(day, now: noon.addingTimeInterval(3600))
    expect("today: builds per project and commit", ts.builds, 5)
    expect("today: failed builds deduplicated, no PRs, no lock refusals", ts.failedBuilds, 3)
    expect("today: failed projects", ts.failedProjects, 2)
    expect("today: stuck PRs apart (a later merge clears one)", ts.stuckPRs, 2)
    expect("today: old pair matches", "\(JournalStats.today(day, now: noon.addingTimeInterval(3600)))", "(all: 5, failed: 3)")
    expect("today: failed text", HeaderRules.failedBuildsText(ts), L("3 failed builds in 2 projects", "3 fehlgeschlagene Builds in 2 Projekten"))
    expect("today: stuck text", HeaderRules.stuckPRsText(ts), L("2 PRs stuck", "2 PRs hängen"))
    expect("today: nothing failed, no text", HeaderRules.failedBuildsText(JournalStats.Today(builds: 3)), "")
    expect("today: subtitle", HeaderRules.todayText(ts).components(separatedBy: " · ").count, 3)
}
