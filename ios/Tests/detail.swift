// Checks for the detail and deploy extras (IDEEN-72 B/C and the additions). Called once from main.swift.

import Foundation

func runDetailChecks() {
    let d0 = Date(timeIntervalSince1970: 1_800_000_000)
    func r(_ id: String, _ st: String, _ at: Double, _ dur: Double = 60, title: String? = nil) -> DeployRecord {
        DeployRecord(id: id, state: st, at: d0.addingTimeInterval(at), finishedAt: d0.addingTimeInterval(at + dur), sha: "abc\(id)", title: title)
    }
    let recent = [r("5", "ERROR", 400), r("4", "ERROR", 300), r("3", "READY", 200, 30), r("2", "READY", 100, 90), r("1", "READY", 0)]
    check(HistoryInsight.streak(recent) == (0, 2) && HistoryInsight.streakText(recent)?.contains("2") == true, "insight: failure streak")
    check(HistoryInsight.streak(Array(recent.dropFirst(2))) == (3, 0) && HistoryInsight.streakText(Array(recent.dropFirst(2))) != nil, "insight: success streak")
    check(HistoryInsight.streak([]) == (0, 0) && HistoryInsight.streakText([r("1", "READY", 0)]) == nil, "insight: no streak worth saying")
    check(HistoryInsight.extremes(recent)?.fastest == 30 && HistoryInsight.extremes(recent)?.slowest == 90 && HistoryInsight.extremes([r("1", "READY", 0)]) == nil, "insight: fastest and slowest")
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    check(HistoryInsight.busiestWeekday(recent, calendar: cal) != nil || recent.count < 4, "insight: busiest weekday needs a clear winner")
    check(HistoryInsight.busiestWeekday([r("1", "READY", 0)], calendar: cal) == nil, "insight: busiest weekday needs four deploys")
    let titled = [r("1", "READY", 0, title: "Fix login"), r("2", "ERROR", 10, title: "Add cart")]
    check(HistoryInsight.search(titled, "login").map(\.id) == ["1"] && HistoryInsight.search(titled, "abc2").map(\.id) == ["2"] && HistoryInsight.search(titled, " ").count == 2 && HistoryInsight.search(titled, "error").map(\.id) == ["2"], "insight: search")
    check(HistoryInsight.days([r("1", "READY", 0), r("2", "READY", 86_400 * 2), r("3", "READY", 86_400 * 2 + 60)], calendar: cal).map { $0.items.count } == [2, 1], "insight: one block per day, newest first")
    check(HistoryInsight.rollbackSpan(recent, target: "2") == 3 && HistoryInsight.rollbackSpan(recent, target: "zzz") == nil, "insight: rollback span")
    check(HistoryInsight.oldTarget(r("1", "READY", 0), now: d0.addingTimeInterval(31 * 86_400)) && !HistoryInsight.oldTarget(r("1", "READY", 0), now: d0.addingTimeInterval(86_400)), "insight: old rollback target")
    let fri17 = cal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 17))!, tue = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 17))!
    let sat = cal.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!
    check(HistoryInsight.timeHint(now: fri17, calendar: cal) != nil && HistoryInsight.timeHint(now: sat, calendar: cal) != nil && HistoryInsight.timeHint(now: tue, calendar: cal) == nil, "insight: Friday and weekend hint")
    check(HistoryInsight.remaining(elapsed: 30, typical: 120)?.contains("left") == true || HistoryInsight.remaining(elapsed: 30, typical: 120)?.contains("noch") == true, "insight: time left")
    check(HistoryInsight.remaining(elapsed: 500, typical: 120) != nil && HistoryInsight.remaining(elapsed: 5, typical: nil) == nil, "insight: slower than usual, and unknown")
    check(HistoryInsight.logCounts(["ok", "Error: x", "warn: y", "Build failed", "warning z"]) == (2, 2), "insight: log counts")
    let names = [EnvName(name: "A", targets: [], changed: d0.addingTimeInterval(-86_400)), EnvName(name: "B", targets: [], changed: d0.addingTimeInterval(-86_400 * 30)), EnvName(name: "C", targets: [], changed: nil)]
    check(HistoryInsight.recentEnvChanges(names, now: d0) == ["A"], "insight: recently changed variables")
    let info = PendingInfo(commits: [.init(author: "Bo", at: nil, title: "a"), .init(author: "Ann", at: nil, title: "b"), .init(author: "Bo", at: nil, title: "c")], files: 1, additions: 1, deletions: 0, filesCapped: false)
    check(info.authors == ["Bo", "Ann"], "insight: authors by commits")
}
