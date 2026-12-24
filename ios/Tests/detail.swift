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
    check(AdaptiveLayout.readableMargin(390) == nil && AdaptiveLayout.readableMargin(900) == 100, "detail: readable lines on a wide screen")
    // IDEEN-74 B: the status section of the detail.
    check(DetailStatus.platformText(.render, kind: "static_site") == "Render · Static Site" && DetailStatus.platformText(.vercel, kind: nil) == "Vercel", "detail: the platform with its service type")
    check(DetailStatus.progress(elapsed: 30, typical: 120) == 0.25 && DetailStatus.progress(elapsed: 500, typical: 120) == 1 && DetailStatus.progress(elapsed: 5, typical: nil) == nil && DetailStatus.progress(elapsed: 5, typical: 0) == nil, "detail: build progress")
    check(DetailStatus.slow(elapsed: 200, typical: 120) && !DetailStatus.slow(elapsed: 100, typical: 120) && !DetailStatus.slow(elapsed: 900, typical: nil), "detail: slower than usual")
    let old = Date(timeIntervalSince1970: 1_000), began = Date(timeIntervalSince1970: 50_000)
    check(DetailStatus.runStart(state: "starting", building: false, latestAt: old, followed: nil) == nil
          && DetailStatus.runStart(state: "building", building: false, latestAt: old, followed: began) == began
          && DetailStatus.runStart(state: "building", building: true, latestAt: old, followed: began) == old
          && DetailStatus.runStart(state: "rollback", building: false, latestAt: old, followed: began) == nil,
          "detail: a followed run counts from its own start, not from the build before; a rollback has none")
    check(DetailStatus.span(30).contains("minute") || DetailStatus.span(30).contains("Minute"), "detail: span under a minute")
    check(DetailStatus.span(7200).contains("2") && DetailStatus.span(86_400 * 3).contains("3") && !DetailStatus.span(86_400 * 3).lowercased().contains("ago"), "detail: span in days and hours")
    check(DetailStatus.riskKey(provider: .vercel, name: "shop-web", id: "prj_1") == "Vercel/shop-web" && DetailStatus.riskKey(provider: .render, name: "api", id: "srv-1") == "Render/srv-1", "detail: risk key")
    let noteAt = Date(timeIntervalSince1970: 1_800_000_000)
    let rk = ["Vercel/shop-web": "red|migration"]
    check(DetailStatus.risk(risks: rk, key: "Vercel/shop-web", noteAt: noteAt, now: noteAt.addingTimeInterval(60))?.reason == "migration"
          && DetailStatus.risk(risks: rk, key: "Vercel/shop-web", noteAt: noteAt, now: noteAt.addingTimeInterval(90_000)) == nil
          && DetailStatus.risk(risks: rk, key: "Render/x", noteAt: noteAt, now: noteAt) == nil
          && DetailStatus.risk(risks: ["k": "red"], key: "k", noteAt: noteAt, now: noteAt)?.reason == nil, "detail: Mac risk rating")
    check(DetailStatus.repoURL("acme/shop-web")?.absoluteString == "https://github.com/acme/shop-web" && DetailStatus.repoURL("nope") == nil && DetailStatus.repoURL("a/b/c") == nil && DetailStatus.repoURL("a/ b") == nil, "detail: repo link")
    check(DetailStatus.repoAndBranch("a/b", "").branch == nil && DetailStatus.repoAndBranch("a/b", "main").branch == "main", "detail: branch apart")
    check(DetailStatus.prCountSpoken(100, capped: true).contains("100") && DetailStatus.prCountSpoken(3, capped: false) == "3", "detail: capped PR count read aloud")
    check(RenderAction.allCases.allSatisfy { $0.confirmTitle("shop-web").contains("shop-web") && $0.confirmTitle("shop-web").hasSuffix("?") && !$0.verb.contains("…") },
          "detail: the service question names the project")
    check(DetailStatus.domainURL("shop.example")?.absoluteString == "https://shop.example" && DetailStatus.domainURL("http://shop.example")?.absoluteString == "http://shop.example"
          && DetailStatus.domainURL("javascript://x") == nil && DetailStatus.domainURL("") == nil, "detail: a domain link gets https only without a scheme")
    check(DetailStatus.deployTitle(sha: "a1b2c3d4e5", failed: false, changed: true) == L("Deploy a1b2c3d …", "a1b2c3d deployen …")
          && DetailStatus.deployTitle(sha: "a1b2c3d4e5", failed: true, changed: true) == L("Deploy a1b2c3d again …", "a1b2c3d erneut deployen …")
          && DetailStatus.deployTitle(sha: "a1b2c3d4e5", failed: false, changed: false) == L("Deploy again (nothing new) …", "Erneut deployen (nichts Neues) …")
          && DetailStatus.deployTitle(sha: nil, failed: false, changed: true) == L("Deploy the newest commit …", "Neuesten Commit deployen …"), "detail: deploy button names the commit")
    check(DetailStatus.canCancel(buildId: "b", building: true, running: nil) && DetailStatus.canCancel(buildId: "b", building: false, running: "building")
          && !DetailStatus.canCancel(buildId: "b", building: false, running: "rollback") && !DetailStatus.canCancel(buildId: nil, building: true, running: nil)
          && !DetailStatus.canCancel(buildId: "b", building: false, running: nil), "detail: when the build can be canceled")
    check(DetailStatus.rollbackLabel(RollbackTarget(id: "d", sha: "a1b2c3d4")) == "a1b2c3d"
          && DetailStatus.rollbackLabel(RollbackTarget(id: "d", sha: nil)) == nil, "detail: rollback target on the button")
    var gh = PhoneProject(provider: .render, id: "srv", name: "shop-web")
    gh.repo = "acme/shop-web"; gh.branch = "main"; gh.liveSha = "aaaaaaa1"; gh.headSha = "bbbbbbb2"
    let links = DetailCommits.gitHubLinks(gh, name: "shop-web").map(\.1.absoluteString)
    check(links.contains("https://github.com/acme/shop-web/issues/new?title=shop-web:%20") && links.contains("https://github.com/acme/shop-web/commit/aaaaaaa1")
          && links.contains("https://github.com/acme/shop-web/actions?query=branch:main"), "detail: issue title, live commit and actions links")
    gh.liveSha = "bbbbbbb"
    check(!DetailCommits.gitHubLinks(gh, name: "x").contains { $0.1.path.contains("compare") || $0.1.path.hasSuffix("bbbbbbb") }, "detail: no live link when live is the newest")
    check(DetailCommits.offlineText(readAt: d0, now: d0, calendar: cal) != DetailCommits.offlineText(readAt: nil), "detail: the offline banner names the time")
    let long = (1...5).map { r("\($0)", "READY", Double($0) * 1000, 900) }
    let typical = BuildTime.typical(long)
    check(DetailStatus.leftText(started: d0, records: long, typical: typical, now: d0.addingTimeInterval(60), calendar: cal) == DeployPlan.eta(records: long, started: d0, now: d0.addingTimeInterval(60), calendar: cal)
          && DetailStatus.leftText(started: d0, records: long, typical: typical, now: d0.addingTimeInterval(800), calendar: cal) == HistoryInsight.remaining(elapsed: 800, typical: typical),
          "detail: a long wait is given as a clock time")
    check(PrivacyMode.shownTitle("Fix acme checkout", masked: true) == nil && PrivacyMode.shownTitle("Fix it", masked: false) == "Fix it",
          "detail: hidden names hide commit titles")
}
