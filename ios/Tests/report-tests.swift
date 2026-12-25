// Checks of ios/App/WeeklyReport.swift and ReportExtras.swift (IDEEN-74 N): numbers of a period and the one before, DORA
// over all projects with the bands of `deploys dora` (shared cases), percentiles, sparklines, names hidden, the text in
// three templates, CSV, plain titles, groups, hygiene, waiting, the error budget, the year, the spoken sentence, a month
// boundary and summer time. Made-up projects only. Called from main.swift; ios/Tests/team-rules.sh runs them alone.

import Foundation

func runReportTests(fixtures: String) {
    runProfileTests(fixtures: fixtures)
    let iso = ISO8601DateFormatter()
    func at(_ s: String) -> Date { iso.date(from: s)! }
    let utc = TimeZone(identifier: "UTC")!, berlin = TimeZone(identifier: "Europe/Berlin")!
    typealias D = WeeklyReport.Deploy
    let now = at("2026-12-18T15:00:00Z")   // a Friday
    let ds: [D] = [
        D(project: "shop-web", at: at("2026-12-17T10:00:00Z"), seconds: 120, title: "feat(cart): Faster cart (#42) abc1234", mergedAt: at("2026-12-17T09:00:00Z"), owner: "team-web", center: "marketing"),
        D(project: "shop-web", at: at("2026-12-17T12:00:00Z"), rollback: true, owner: "team-web", center: "marketing"),
        D(project: "shop-api", at: at("2026-12-16T08:00:00Z"), failed: true, seconds: 60, errorKind: "build", owner: "team-api"),
        D(project: "shop-api", at: at("2026-12-16T09:00:00Z"), seconds: 300, title: "fix: tax rounding", mergedAt: at("2026-12-16T07:00:00Z"), owner: "team-api"),
        D(project: "shop-api", at: at("2026-12-13T21:00:00Z"), forced: true, seconds: 90, title: "Hotfix"),
        D(project: "help", at: at("2026-12-14T10:00:00Z"), failed: true, seconds: 30, errorKind: "env"),
        D(project: "help", at: at("2026-12-08T10:00:00Z"), seconds: 40),
        D(project: "help", at: at("2026-12-05T10:00:00Z"), seconds: 40),
    ]
    let (cur, prev) = WeeklyReport.periods(days: 7, now: now)
    let n = WeeklyReport.numbers(ds, in: cur, zone: utc)
    check(n.deploys == 3 && n.failures == 2 && n.failureRate == 40 && n.rollbacks == 1 && n.forced == 1, "report: deploys, failures, rate, rollbacks, break glass")
    check(n.buildMinutes == 10 && n.slowest.map(\.seconds) == [300, 120, 90], "report: build minutes and the slowest builds")
    check(n.projects.map(\.name) == ["shop-api", "shop-web", "help"] && n.projects[0].deploys == 2 && n.projects[0].failures == 1, "report: projects, most deploys first")
    check(n.buildP50 == 90 && n.buildP90 == 300, "report: build time p50 and p90 (nearest rank)")
    check(n.outsideHours == 33.3, "report: deploys outside working hours (a Sunday evening)")
    check(n.errorKinds.map(\.kind) == ["build", "env"], "report: error kinds")
    let b = WeeklyReport.numbers(ds, in: prev, zone: utc)
    check(b.deploys == 2 && b.failures == 0, "report: the week before")
    let empty = WeeklyReport.numbers([], in: cur, zone: utc)
    check(empty.deploys == 0 && empty.failureRate == nil && empty.outsideHours == nil && empty.buildP50 == nil, "report: an empty period divides by nothing")

    // Percentiles and sparklines (1013, 1015, 1016)
    check(WeeklyReport.percentile([], 50) == nil && WeeklyReport.percentile([5], 90) == 5 && WeeklyReport.percentile([1, 2, 3, 4], 50) == 2
          && WeeklyReport.percentile([1, 2, 3, 4], 75) == 3 && WeeklyReport.percentile([4, 1, 3, 2], 100) == 4, "report: nearest-rank percentile")
    check(WeeklyReport.sparkline([0, 1, 2, 4, 8, nil]) == "▁▁▂▄█ " && WeeklyReport.sparkline([]) == "" && WeeklyReport.sparkline([0, 0]) == "▁▁", "report: sparkline")
    check(WeeklyReport.perDay(ds, in: cur, zone: utc).count == 8 && WeeklyReport.perDay(ds, in: cur, zone: utc).compactMap { $0 }.reduce(0, +) == 3, "report: deploys per day")

    // DORA (994, 995, 996)
    let d = WeeklyReport.dora(ds, in: cur)
    check(d.deploys == 3 && d.days == 7 && d.leadTime == 3600 * 1.5 && d.changeFailureRate == 33.3 && d.timeToRestore == 3600, "report: DORA over all projects")
    check(d.bands["frequency"] == "high" && d.bands["changeFailureRate"] == "low" && d.bands["timeToRestore"] == "high", "report: DORA bands")
    if let data = try? Data(contentsOf: URL(fileURLWithPath: fixtures + "/dora-bands/cases.json")),
       let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let cases = doc["cases"] as? [[String: Any]] {
        for (i, c) in cases.enumerated() {
            let x = c["in"] as! [String: Any]
            let got = WeeklyReport.bands(deploys: x["deploys"] as! Int, days: x["days"] as! Int, leadTime: x["leadTime"] as? Double,
                                         changeFailureRate: x["changeFailureRate"] as? Double, timeToRestore: x["timeToRestore"] as? Double)
            let want = (c["bands"] as! [String: Any]).compactMapValues { $0 as? String }
            check(got == want, "report: DORA bands like deploys dora, case \(i + 1)")
        }
    } else { check(false, "report: the DORA cases are read") }

    // Groups, names hidden (997, 998, 1002)
    let g = WeeklyReport.groups(ds, by: .owner, in: cur, zone: utc)
    check(g.map(\.name) == ["team-api", "team-web", "–"] && g[0].numbers.deploys == 1, "report: per owner")
    check(WeeklyReport.groups(ds, by: .center, in: cur, zone: utc).first?.name == "–", "report: per cost center")
    let ps = WeeklyReport.pseudonyms(["b", "a", "b", "c"] + (0..<30).map { "p\($0)" })
    check(ps["b"] == "Project A" && ps["a"] == "Project B" && ps["c"] == "Project C" && ps["p22"] == "Project Z" && ps["p23"] == "Project AA", "report: pseudonyms")

    // Text (991, 992, 993, 999, 1001, 1004, 1027, 1043, 1046)
    var o = WeeklyReport.Options(); o.filters = ["Vercel", "team acme"]; o.source = "API and Mac"; o.saved = (4, 12.4)
    let t = WeeklyReport.text(ds, now: now, zone: utc, options: o)
    check(t.hasPrefix("## Weekly deploy report (2026-12-11 – 2026-12-18, ") && t.contains(")\nCovers: Vercel, team acme\n"), "report: title, period, zone, filters")
    check(t.contains("- **Deploys**: 3 (before: 2) ▁▁█▁▁██▁") && t.contains("- **Failures**: 2 (40 %) (before: 0)") && t.contains("- **Build minutes**: 10 (before: 1.3)") && t.contains("- **Saved**: 4 builds skipped, ~$12"), "report: the numbers against the week before")
    check(t.contains("**DORA**: 0.43 deploys/day") && t.contains("Went live**: shop-web: Faster cart; shop-api: Tax rounding"), "report: DORA and what went live")
    check(t.hasSuffix("Made on iPhone by Deploy Center, data as of 2026-12-18 15:00, source: API and Mac."), "report: where it comes from")
    var short = o; short.template = .short
    let s = WeeklyReport.text(ds, now: now, zone: utc, options: short)
    check(!s.contains("DORA") && !s.contains("Build minutes") && s.contains("**Failures**"), "report: the short template")
    var tech = o; tech.template = .technical; tech.hideNames = true
    let tx = WeeklyReport.text(ds, now: now, zone: utc, options: tech)
    check(tx.contains("**Build time**: p50 2 min, p90 5 min") && tx.contains("**Break glass**: 1") && tx.contains("**Error kinds**: build 1, env 1")
          && !tx.contains("shop-") && tx.contains("Project"), "report: the technical template, names hidden")
    var month = o; month.kind = .month
    check(WeeklyReport.text(ds, now: now, zone: utc, options: month).contains("Monthly deploy report (2026-11-18"), "report: the month")
    var free = o; free.days = 3
    check(WeeklyReport.text(ds, now: now, zone: utc, options: free).hasPrefix("## Deploy report, 3 days"), "report: a free period")
    check(WeeklyReport.text([], now: now, zone: utc).contains("No deploys in this time."), "report: nothing to report")
    check(WeeklyReport.text(ds, now: at("2026-12-18T23:30:00Z"), zone: berlin).contains("2026-12-12 – 2026-12-19, Europe/Berlin"), "report: the team's zone, not the device's")
    check(WeeklyReport.csv(WeeklyReport.Numbers(projects: [.init(name: "=x", deploys: 1, failures: 0, buildMinutes: 2)])) == "project,deploys,failures,buildMinutes\n\"'=x\",1,0,2.0\n",
          "report: CSV, defused")
    check(WeeklyReport.sections.prefix(7) == ["Deploys", "Failures", "Build minutes", "Rolled back", "Saved", "Slowest builds", "Projects"], "report: the sections of deploys report")

    // Month boundary and summer time (1044)
    let dst = [D(project: "a", at: at("2026-10-24T22:30:00Z")), D(project: "a", at: at("2026-10-25T22:30:00Z")), D(project: "a", at: at("2026-10-31T23:30:00Z"))]
    let pd = WeeklyReport.perDay(dst, in: .init(from: at("2026-10-24T22:00:00Z"), to: at("2026-11-01T23:00:00Z")), zone: berlin)
    check(pd.count == 8 && pd[0] == 2 && pd[1] == 0 && pd[7] == 1, "report: days across the summer time change and the month in Berlin")

    // Plain titles, release notes (1023, 1024)
    check(WeeklyReport.plain("fix(api)!: handle  nulls (#12) 0123abcd") == "Handle nulls" && WeeklyReport.plain("Merge sha deadbeef1") == "Merge sha", "report: titles without hashes and prefixes")
    check(WeeklyReport.releaseNotes(ds, in: cur) == "### shop-api\n- Tax rounding\n\n### shop-web\n- Faster cart" && WeeklyReport.releaseNotes([], in: cur) == "Nothing went live.",
          "report: release notes per project")

    // Hygiene (1030–1036, 1038)
    let facts: [ReportExtras.ProjectFacts] = [
        .init(name: "old", lastLive: at("2026-08-01T00:00:00Z"), owner: "team-web", approvals: 1, branchProtected: true),
        .init(name: "shop-web", lastLive: at("2026-12-17T00:00:00Z"), owner: nil, approvals: 0, branchProtected: false, oldPublicPreviews: 2),
        .init(name: "tidy", lastLive: at("2026-12-17T00:00:00Z"), owner: "team-api", approvals: nil, branchProtected: nil),
        .init(name: "never", lastLive: nil, owner: "x", approvals: 2, branchProtected: true),
    ]
    let h = ReportExtras.hygiene(facts, keys: ["Vercel": at("2026-12-25T00:00:00Z"), "Render": at("2027-06-01T00:00:00Z")], now: now)
    check(h.findings["old"] == [.stale] && h.findings["shop-web"] == [.noOwner, .unguarded, .unprotected, .oldPreviews] && h.findings["tidy"] == nil
          && h.findings["never"] == [.stale], "hygiene: findings, unknown is no finding")
    check(h.score == 25 && h.tidy == 1 && h.total == 4 && h.keysExpiring == ["Vercel"], "hygiene: the score of deploys project-hygiene, keys")
    check(ReportExtras.hygiene([], now: now).score == 100, "hygiene: no projects")
    check(ReportExtras.text(h).hasPrefix("Hygiene: 1 of 4 project(s) tidy (score 25)\n- never: no deploy for 90 days"), "hygiene: text")

    // Routine (1003, 1006, 1008)
    check(ReportExtras.nextReady(after: at("2026-12-18T14:00:00Z"), zone: berlin) == at("2026-12-18T15:00:00Z")
          && ReportExtras.nextReady(after: at("2026-12-18T15:00:00Z"), zone: berlin) == at("2026-12-25T15:00:00Z"), "report ready: Friday 16:00 team time")
    check(ReportExtras.waiting([at("2026-12-18T14:00:00Z"), nil, at("2026-12-18T13:00:00Z")], now: now) == 3 * 3600, "report: the time waiting, summed")
    check(ReportExtras.approvalWait([600, 1800, -5, 60]) == 600 && ReportExtras.approvalWait([]) == nil, "report: approval wait, the median")

    // Error budget (1022)
    let eb = ReportExtras.errorBudget(slo: 99.9, days: 30, downMinutes: 17.28)
    check(eb == .init(allowedMinutes: 43.2, usedMinutes: 17.28, usedPercent: 40, over: false), "error budget: 99.9 % over 30 days")
    check(ReportExtras.errorBudget(slo: 100, days: 30, downMinutes: 1) == nil && ReportExtras.errorBudget(slo: 99, days: 1, downMinutes: .nan) == nil, "error budget: no budget, bad input")
    check(ReportExtras.says(eb!, slo: 99.9) == "SLO 99.9 %: 40 % of the error budget used (43.2 min)"
          && ReportExtras.says(ReportExtras.errorBudget(slo: 99, days: 1, downMinutes: 20)!, slo: 99).hasPrefix("SLO 99 %: error budget used up (139 %"), "error budget: said")

    // MDM recipients (1026)
    let m = ManagedConfig.read(["reportRecipients": ["LEAD@example.com", "ops@example.org"]])
    check(m.reportRecipients == ["lead@example.com", "ops@example.org"] && m.problems.isEmpty, "report: recipients from the MDM")
    check(ManagedConfig.read(["reportRecipients": ["not-an-address"]]).problems.contains { $0.hasPrefix("reportRecipients") }
          && ManagedConfig.read(["reportRecipients": (0..<21).map { "p\($0)@example.com" }]).reportRecipients == nil, "report: bad or too many recipients")

    // The year (1029), spoken (1049)
    let y = ReportExtras.year(ds, year: 2026, zone: utc)
    check(y.deploys == 5 && y.failures == 2 && y.busiestMonth == 12 && y.projects == 3 && y.fastestRestore == 3600, "the year: team counts, no people")
    check(ReportExtras.spoken(n, before: b) == "This week: 3 deploys, 2 failed, 1 more than the week before."
          && ReportExtras.spoken(empty, before: b) == "No deploys this week."
          && ReportExtras.spoken(WeeklyReport.Numbers(deploys: 1), before: WeeklyReport.Numbers()) == "This week: 1 deploy, none failed.", "spoken: the week in one sentence")
}

/// Profile fulfilment (PolicyCheck) and its report over time.
func runProfileTests(fixtures: String) {
    let root = URL(fileURLWithPath: fixtures).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    // The app's points are docs/policy-profiles.json.
    let doc = (try? Data(contentsOf: root.appendingPathComponent("docs/policy-profiles.json")))
        .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: [[String: Any]]] } ?? [:]
    check(Set(doc.keys) == Set(PolicyCheck.Profile.allCases.map(\.rawValue)), "profiles: the file names the app's profiles")
    for p in PolicyCheck.Profile.allCases {
        let listed = (doc[p.rawValue] ?? []).map { PolicyCheck.Point($0["id"] as? String ?? "", atLeast: $0["atLeast"] as? Int, atMost: $0["atMost"] as? Int) }
        check(listed == p.points, "profiles: \(p.rawValue) has the points of docs/policy-profiles.json")
        // Every template of the CLI meets its own profile.
        let cli = Process(), pipe = Pipe()
        cli.executableURL = root.appendingPathComponent("deploys")
        cli.arguments = ["policy", "template", p.rawValue]
        cli.standardOutput = pipe
        try? cli.run()
        let template = pipe.fileHandleForReading.readDataToEndOfFile()
        cli.waitUntilExit()
        let f = PolicyCheck.fulfilment(p, teamFile: template, project: "shop-web")
        check(!template.isEmpty && f.missing.isEmpty, "profiles: the template \(p.rawValue) meets all points (\(f.missing.map(\.id)))")
    }
    let none = PolicyCheck.fulfilment(.regulated, teamFile: nil, project: "shop-web")
    check(none.met == 0 && none.total == 9, "profiles: no team file meets nothing of regulated")
    let file = Data(#"{"approvals":1,"approvalsValidHours":48,"dismissStale":true,"requireTicket":"yes","iphone":{"allowDeploy":false},"projects":{"shop-web":{"approvals":0}}}"#.utf8)
    let web = PolicyCheck.fulfilment(.regulated, teamFile: file, project: "shop-web")
    check(web.met == 2 && !web.missing.map(\.id).contains("dismissStale") && !web.missing.map(\.id).contains("iphoneHours"),
          "profiles: the project's entry counts, a wrong value does not, no iPhone deploys counts as restricted")
    check(PolicyCheck.fulfilment(.regulated, teamFile: file, project: "shop-api").met == 3, "profiles: another project keeps the file's approvals")
    check(PolicyCheck.shownProfiles(ManagedConfig()) == PolicyCheck.Profile.allCases
          && PolicyCheck.shownProfiles(ManagedConfig.read(["complianceProfile": "Regulated"])) == [.regulated], "profiles: MDM picks one")
    let wrong = ManagedConfig.read(["complianceProfile": "bank"])
    check(wrong.complianceProfile == nil && wrong.problems.count == 1, "profiles: an unknown MDM profile is a problem")

    func snap(_ month: String, _ met: Int, project: String = "a") -> WeeklyReport.ProfileSnapshot {
        .init(month: month, project: project, profile: "regulated", met: met, total: 9)
    }
    var list = [snap("2026-10", 5), snap("2026-11", 7), snap("2026-11", 1, project: "b")]
    list = WeeklyReport.record(snap("2026-11", 6), in: list)
    check(list.count == 3 && list.contains(snap("2026-11", 6)) && !list.contains(snap("2026-11", 7)), "profiles: the last reading of a month counts")
    let text = WeeklyReport.profileReport(list, project: "a", shown: "Shop", profile: "regulated", title: "regulated") ?? ""
    check(text.contains("Shop") && text.contains("**2026-10**: 5/9\n") && text.contains("**2026-11**: 6/9 (+1)"), "profiles: one line per month with the change")
    check(WeeklyReport.profileReport(list, project: "c", shown: "C", profile: "regulated", title: "regulated") == nil, "profiles: no reading, no report")
    var long: [WeeklyReport.ProfileSnapshot] = []
    for i in 0..<30 { long = WeeklyReport.record(snap(String(format: "%04d-%02d", 2020 + i / 12, i % 12 + 1), 1), in: long) }
    check(long.count == WeeklyReport.profileMonths && long.first?.month == "2020-07", "profiles: 24 months are kept")
}
