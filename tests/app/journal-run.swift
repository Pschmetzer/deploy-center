// App tests: the run of clean deploys, the days since the last failure, and the build time spread per project.

import Foundation

@MainActor func suite_journal_run() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func e(_ ago: Double, _ result: String, name: String = "app", secs: Double? = nil, platform: String = "vercel", detail: String? = nil) -> JournalEntry {
        JournalEntry(at: now.addingTimeInterval(-ago), platform: platform, name: name, result: result, seconds: secs, detail: detail)
    }
    let day = 86_400.0

    expect("no deploy, no run", JournalStats.cleanRun([], now: now, calendar: cal) == nil, true)
    let log = [e(5 * day, "live"), e(4 * day, "failed"), e(3 * day, "live"), e(2 * day, "forced"), e(day, "live"), e(60, "preview")]
    let run = JournalStats.cleanRun(log, now: now, calendar: cal)
    expect("three clean deploys since the failure (a preview is no deploy)", run?.streak ?? -1, 3)
    expect("days since the failure", run?.daysSinceFailure ?? -1, 4)
    expect("a failure at the end ends the run", JournalStats.cleanRun(log + [e(10, "failed")], now: now, calendar: cal)?.streak ?? -1, 0)
    expect("a rollback ends the run too", JournalStats.cleanRun(log + [e(10, "rollback")], now: now, calendar: cal)?.streak ?? -1, 0)
    expect("no failure in the history: no days", JournalStats.cleanRun([e(day, "live")], now: now, calendar: cal)?.daysSinceFailure == nil, true)
    let pr = JournalEntry(at: now.addingTimeInterval(-5), platform: "github", name: "a/b#12", result: "failed", seconds: nil, detail: nil)
    expect("a failed pull request merge is no failed build", JournalStats.cleanRun(log + [pr], now: now, calendar: cal)?.streak ?? -1, 3)
    let lock = e(5, "failed", detail: "being started already")
    expect("a refused double start is no failed build", JournalStats.cleanRun(log + [lock], now: now, calendar: cal)?.streak ?? -1, 3)
    // Every figure from the history leaves both out, not only the run.
    expect("outcomes: no pull request merges, no refused starts", JournalStats.outcomes([pr, lock, e(9, "live")]).count, 1)
    expect("week goals: a failed merge is no failed deploy", WeekGoals.failedThisWeek([pr, lock], now: now, calendar: cal), 0)
    expect("idle: a pull request is no project", WeekGoals.idle([pr], days: 0, now: now).isEmpty, true)
    expect("day close: a failed merge is no failed project", DayClose.day([pr, lock], now: now, calendar: cal).failed, [])
    expect("no figures before the first entry", JournalStats.covers(oldest: now, end: now.addingTimeInterval(-day)), false)
    expect("figures once the history reaches back", JournalStats.covers(oldest: now.addingTimeInterval(-2 * day), end: now.addingTimeInterval(-day)), true)
    expect("a failure today says today", JournalStats.cleanRun([e(60, "failed")], now: now, calendar: cal)?.daysSinceFailure ?? -1, 0)
    expect("no line for no deploys", JournalStats.cleanRunLine(nil) == nil, true)
    expect("the line names the run", JournalStats.cleanRunLine(JournalStats.CleanRun(streak: 12, daysSinceFailure: nil))?.contains("12") == true, true)

    expect("p50 of five", JournalStats.percentile([5, 1, 3, 2, 4], 0.5) ?? -1, 3.0)
    expect("p95 of twenty is the 19th", JournalStats.percentile((1...20).map(Double.init), 0.95) ?? -1, 19.0)
    expect("percentile of nothing", JournalStats.percentile([], 0.5) == nil, true)

    let fast = (1...6).map { e(Double($0) * 100, "live", name: "fast", secs: Double(10 * $0)) }
    let few = (1...3).map { e(Double($0) * 100, "live", name: "few", secs: 50) }
    let spread = JournalStats.buildSpread(fast + few + [e(1, "failed", name: "fast", secs: 999)])
    expect("only projects with enough builds", spread.map(\.name), ["fast"])
    expect("p50 and p95 of the good builds", [spread.first?.p50 ?? -1, spread.first?.p95 ?? -1, Double(spread.first?.count ?? -1)] as [Double], [30, 60, 6] as [Double])
}
