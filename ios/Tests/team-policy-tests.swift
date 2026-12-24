// Tests of TeamPolicy, TeamFileText, SupplyChain, AdminSummary, TeamDaily and the audit log's account label
// (IDEEN-74 X, Y and Nachträge). Foundation only: runs in ios/Tests/team-rules.sh on Linux and in ios/test.sh on a Mac.

import Foundation

func runTeamPolicyTests(fixtures: String) {
    let now = Date(timeIntervalSince1970: 1_800_000_000)   // a Friday, 08:00 UTC
    func file(_ o: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: o)) ?? Data() }

    // Reading the rules: a project's entry over the top level.
    var r = TeamPolicy.read(file(["requireGreenMain": true, "maxDeploysPerDay": 5, "projects": ["web": ["maxDeploysPerDay": 2, "lockWhileBuilding": true, "requireStaging": "QA"]]]), project: "web")
    check(r.problems.isEmpty && r.requireGreenMain && r.maxDeploysPerDay == 2, "team policy: the project's entry wins, the top level fills in")
    check(r.lockWhileBuilding == "Production" && r.requireStaging == "QA", "team policy: true is Production, a name stays")
    check(TeamPolicy.read(file(["bakeMinutes": true, "revertsNeedApproval": "maybe"]), project: nil).problems.count == 2, "team policy: wrong types are problems")
    check(TeamPolicy.read(Data([0xEF, 0xBB, 0xBF]) + file(["requireGreenMain": true]), project: nil).requireGreenMain, "team policy: a byte-order mark is fine")

    // 1414, 1416: a newer version is refused (fail closed).
    r = TeamPolicy.read(file(["version": 99]), project: nil)
    var res = TeamPolicy.evaluate(r, TeamPolicy.Inputs(), now: now)
    check(!res.allowed && res.refusals.first?.rule == "version", "team policy: version 99 is refused")
    check(TeamPolicy.evaluate(TeamPolicy.read(file(["version": 1]), project: nil), TeamPolicy.Inputs(), now: now).allowed, "team policy: version 1 is fine")
    check(!TeamPolicy.evaluate(TeamPolicy.read(file(["version": "x"]), project: nil), TeamPolicy.Inputs(), now: now).allowed, "team policy: a wrong version is refused")

    // 1405–1409: counts from the history.
    let runs = [TeamPolicy.Run(at: now.addingTimeInterval(-600), result: "other", id: "a"),
                TeamPolicy.Run(at: now.addingTimeInterval(-500), result: "live", id: "a"),
                TeamPolicy.Run(at: now.addingTimeInterval(-3000), result: "failed"),
                TeamPolicy.Run(at: now.addingTimeInterval(-86400 * 2), result: "live", id: "old")]
    let c = TeamPolicy.counts(runs, now: now)
    check(c.today == 1 && c.lastStart == now.addingTimeInterval(-500), "team policy: one deploy today (same id once), last start")
    var i = TeamPolicy.Inputs(); i.runs = runs
    r = TeamPolicy.read(file(["maxDeploysPerDay": 1, "minMinutesBetweenDeploys": 30, "noDeployAfterFailureMinutes": 60]), project: nil)
    res = TeamPolicy.evaluate(r, i, now: now)
    check(res.refusals.map(\.rule) == ["maxDeploysPerDay", "minMinutesBetweenDeploys", "noDeployAfterFailureMinutes"], "team policy: day limit, gap and pause all said")
    check(res.recheckAt == now.addingTimeInterval(-3000 + 3600), "team policy: the first time a refusal lifts (1434)")
    i.rollback = true
    check(!TeamPolicy.evaluate(r, i, now: now).refusals.contains { $0.rule == "noDeployAfterFailureMinutes" }, "team policy: a rollback is not held back by the pause")

    // Rules that need GitHub: nil inputs refuse (fail closed).
    r = TeamPolicy.read(file(["blockOnCriticalAlerts": true, "requireGreenMain": true, "requireNoOpenIncident": true, "lockWhileBuilding": true]), project: nil)
    check(r.needsGitHub, "team policy: these rules need GitHub")
    res = TeamPolicy.evaluate(r, TeamPolicy.Inputs(), now: now)
    check(res.refusals.count == 4, "team policy: nothing read, four refusals")
    i = TeamPolicy.Inputs(); i.criticalAlerts = 0; i.mainState = "green"; i.incidents = []; i.building = TeamPolicy.Deployment(state: "success")
    check(TeamPolicy.evaluate(r, i, now: now).allowed, "team policy: all clear")
    i.criticalAlerts = 2; i.mainState = "pending"; i.incidents = [TeamPolicy.Incident(number: 7, title: "Checkout down", sev: 1)]
    i.building = TeamPolicy.Deployment(state: "in_progress", creator: "dev-two")
    res = TeamPolicy.evaluate(r, i, now: now)
    check(res.refusals.map(\.rule).sorted() == ["blockOnCriticalAlerts", "lockWhileBuilding", "requireGreenMain", "requireNoOpenIncident"], "team policy: alerts, main, incident and a running build")
    check(res.refusals.contains { $0.why.contains("dev-two") && $0.why.contains("#7") == false }, "team policy: the running build names its starter")

    // 1395, 1396, 1398: staging first, its age, and the bake time.
    r = TeamPolicy.read(file(["requireStaging": true, "bakeMinutes": 30]), project: nil)
    i = TeamPolicy.Inputs(); i.sha = "0123456789abcdef"
    check(TeamPolicy.evaluate(r, i, now: now).refusals.first?.rule == "requireStaging", "team policy: staging unread is refused")
    i.staging = TeamPolicy.Deployment(state: "failure")
    check(TeamPolicy.evaluate(r, i, now: now).refusals.first?.why.contains("0123456") == true, "team policy: no successful staging deploy")
    i.staging = TeamPolicy.Deployment(state: "success", at: now.addingTimeInterval(-600))
    res = TeamPolicy.evaluate(r, i, now: now)
    check(res.refusals.first?.rule == "bakeMinutes" && res.recheckAt == now.addingTimeInterval(1200), "team policy: still baking, ready in 20 min")
    i.staging?.at = now.addingTimeInterval(-3600)
    check(TeamPolicy.evaluate(r, i, now: now).allowed, "team policy: baked")
    i.stagingMaxHours = 1
    check(TeamPolicy.stagingProof(i.staging, maxHours: 1, now: now) == .tooOld(1), "team policy: staging older than allowed")
    check(TeamPolicy.stagingLine(i.staging, env: "Staging", failedSince: false, now: now)?.contains("60 min") == true, "team policy: on staging for 60 min")

    // 1467, 1468, 1470: reverts and the SEV1 waiver. sensitivePaths: one approval more.
    r = TeamPolicy.read(file(["revertsNeedApproval": false, "sensitivePaths": ["migrations/"]]), project: nil)
    i = TeamPolicy.Inputs(); i.need = 1; i.headMessage = "Revert \"Add x\""; i.changedPaths = ["migrations/1.sql"]
    res = TeamPolicy.evaluate(r, i, now: now)
    check(res.allowed && res.need == 0, "team policy: a revert needs no approval when the file says so")
    i.headMessage = "Add x"
    check(TeamPolicy.evaluate(r, i, now: now).need == 2, "team policy: a sensitive path asks one approval more")
    r = TeamPolicy.read(file(["revertsNeedApproval": "incident"]), project: nil)
    let sev1 = [TeamPolicy.Incident(number: 1, title: "x", sev: 1)], sev3 = [TeamPolicy.Incident(number: 2, title: "y", sev: 3)]
    check(TeamPolicy.approvalWaived(rollback: true, revert: false, rules: r, incidents: sev1), "team policy: rollbacks need no approval during a SEV1")
    check(!TeamPolicy.approvalWaived(rollback: true, revert: false, rules: r, incidents: sev3), "team policy: not during a SEV3")
    check(TeamPolicy.approvalWaived(rollback: false, revert: true, rules: r, incidents: sev1), "team policy: a revert during a SEV1 with \"incident\"")
    check(!TeamPolicy.approvalWaived(rollback: false, revert: true, rules: TeamPolicy.read(file([:]), project: nil), incidents: sev1), "team policy: reverts need approval by default")

    // The shared fixture: the same globs and reverts as lib/teampolicy.sh.
    if let d = FileManager.default.contents(atPath: fixtures + "/../../../tests/fixtures/shared/team-policy-paths.json"),
       let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
        for (n, g) in ((o["globs"] as? [[String: Any]]) ?? []).enumerated() {
            let got = TeamPolicy.matching(g["globs"] as? [String] ?? [], g["paths"] as? [String] ?? [])
            check(got == (g["match"] as? [String] ?? []).sorted(), "team policy: shared glob \(n) (\(got))")
        }
        for (n, v) in ((o["reverts"] as? [[String: Any]]) ?? []).enumerated() {
            check(TeamPolicy.isRevert(v["message"] as? String ?? "") == (v["revert"] as? Bool ?? false), "team policy: shared revert \(n)")
        }
    } else { check(false, "team policy: the shared fixture is readable") }

    // TeamFileText: 1378, 1380, 1381, 1383, 1384, 1387, 1388, 1439, 1440.
    check(TeamFileText.problem(Data("{\n  \"a\": 1,\n  \"b\" 2\n}".utf8))?.contains("line 3") == true, "team file: a JSON error names its line")
    check(TeamFileText.problem(Data("{\"a\":1}\r\n".utf8)) == nil && TeamFileText.problem(Data([0xEF, 0xBB, 0xBF]) + Data("{}".utf8)) == nil, "team file: CRLF and BOM read")
    check(TeamFileText.problem(Data(repeating: 0x20, count: TeamFileText.maxBytes + 1))?.contains("256") == true, "team file: larger than 256 KB is refused")
    check(TeamFileText.problem(Data("[1]".utf8)) != nil, "team file: a list is no team file")
    check(TeamFileText.searchPaths(rootDirectory: "/apps/shop/") == ["apps/shop/deploy-center.json", "apps/shop/.deploy-center.json", "deploy-center.json", ".deploy-center.json"], "team file: the project's folder first")
    check(TeamFileText.searchPaths(rootDirectory: "../etc/./x").first == "etc/x/deploy-center.json", "team file: no .. in a folder")
    check(TeamFileText.pick(found: ["deploy-center.json", ".deploy-center.json"], rootDirectory: nil) == .ambiguous("deploy-center.json", ".deploy-center.json"), "team file: both names is an error")
    check(TeamFileText.pick(found: ["deploy-center.json", "apps/shop/.deploy-center.json"], rootDirectory: "apps/shop") == .file("apps/shop/.deploy-center.json"), "team file: the folder's file wins")
    check(TeamFileText.pick(found: [], rootDirectory: "x") == .none, "team file: none")
    let commits: [(String, [String]?)] = [("a", ["apps/shop/x.ts"]), ("b", ["apps/blog/y.ts"]), ("c", nil), ("d", ["apps/shopping/z"])]
    check(TeamFileText.touching(commits, folder: "apps/shop") { $0.1 }.map(\.0) == ["a", "c"], "team file: only commits in the folder wait (unknown files count)")
    check(TeamFileText.touching(commits, folder: nil) { $0.1 }.count == 4, "team file: no folder, every commit")
}

func runSupplyChainTests(fixtures: String) {
    // The counts `deploys vulns` gives for the same alerts (tests/x/vulns.sh reads this file too).
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("vulns/cases.json")
    if let data = try? Data(contentsOf: url), let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !cases.isEmpty {
        for c in cases {
            let w = c["want"] as? [String: Int] ?? [:]
            let a = SupplyChain.count(dependabot: c["alerts"] as? [[String: Any]] ?? [])
            let same = a.critical == w["critical"] && a.high == w["high"] && a.medium == w["medium"] && a.low == w["low"]
            check(same, "supply chain: same counts as `deploys vulns`: \(c["case"] as? String ?? "?")")
        }
    } else { check(false, "supply chain: the vulns fixture can be read") }

    let alerts: [[String: Any]] = [["state": "open", "security_vulnerability": ["severity": "critical"]], ["state": "open", "security_advisory": ["severity": "high"]],
                                   ["state": "open", "security_vulnerability": ["severity": "moderate"]], ["state": "fixed", "security_vulnerability": ["severity": "critical"]]]
    var a = SupplyChain.count(dependabot: alerts)
    check(a.critical == 1 && a.high == 1 && a.medium == 1 && a.low == 0, "supply chain: alerts by severity, fixed ones left out")
    a.secrets = 1
    check(SupplyChain.line(a) == "1 critical, 1 high, 1 secret(s) exposed", "supply chain: the security line")
    check(SupplyChain.matchesVulnerable(a) && !SupplyChain.matchesVulnerable(SupplyChain.Alerts(medium: 2)), "supply chain: is:vulnerable")
    check(SupplyChain.newCritical([3, 1, 2], told: [1]) == [2, 3], "supply chain: each critical alert told once")
    let paths = ["apps/web/package-lock.json", ".github/workflows/ci.yml", "deploy-center.json", ".github/CODEOWNERS", "apps/web/vercel.json", "src/x.ts"]
    check(SupplyChain.hints(paths: paths, messages: ["chore: x [skip ci]"]) == [.lockfiles, .workflows, .teamFile, .codeowners, .hostConfig, .skipCI], "supply chain: every path hint")
    check(SupplyChain.hints(paths: ["src/lockfile.ts", "docs/workflows.md"], messages: ["skip the ci talk"]).isEmpty, "supply chain: look-alikes are no hints")
    check(SupplyChain.PathHint.allCases.allSatisfy { !$0.text.isEmpty }, "supply chain: every hint has a text")
    let au = SupplyChain.authors(["dependabot[bot]", "renovate[bot]"])
    check(au == SupplyChain.Authors(bots: 2, people: 0), "supply chain: bot commits counted apart")
    check(SupplyChain.botsOnlyLine(au, hints: [.lockfiles])?.contains("dependencies") == true, "supply chain: only bots, but lockfiles")
    check(SupplyChain.botsOnlyLine(SupplyChain.authors(["dev-one", "dependabot[bot]"]), hints: []) == nil, "supply chain: people too, no bot line")
    check(SupplyChain.forcePushSuspected(compareStatus: "diverged", lastDeployed: "a", head: "b") == true, "supply chain: diverged is a force-push suspicion")
    check(SupplyChain.forcePushSuspected(compareStatus: "ahead", lastDeployed: "a", head: "b") == false, "supply chain: ahead is fine")
    check(SupplyChain.forcePushSuspected(compareStatus: nil, lastDeployed: "a", head: "b") == nil, "supply chain: no compare, nothing said")
    check(SupplyChain.attested(status: 200, body: Data(#"{"attestations":[{"bundle":{}}]}"#.utf8)) == .yes, "supply chain: attested")
    check(SupplyChain.attested(status: 200, body: Data(#"{"attestations":[]}"#.utf8)) == .no && SupplyChain.attested(status: 404, body: nil) == .no, "supply chain: not attested")
    check(SupplyChain.attested(status: 403, body: nil) == .unknown && SupplyChain.attested(status: nil, body: nil) == .unknown, "supply chain: unknown")
}

func runAdminSummaryTests() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let t = AdminSummary.tiles(AdminSummary.demo)
    check(t.count == AdminSummary.Kind.allCases.count, "admin: one tile per kind")
    check(t.first { $0.kind == .projectsWithoutRules }?.detail == "docs-site", "admin: the project without rules is named")
    check(t.first { $0.kind == .reposWithoutTeamFile }?.count == 1, "admin: repos without a team file")
    check(t.first { $0.kind == .criticalAlerts }?.light == .red && t.first { $0.kind == .approvalsWaiting }?.light == .yellow, "admin: lights")
    check(AdminSummary.overall(t) == .red, "admin: the worst light wins")
    check(AdminSummary.tiles(AdminSummary.Inputs()).allSatisfy { $0.light == .unknown }, "admin: nothing read, nothing claimed")
    let rep = AdminSummary.report(t, now: now)
    check(rep.hasPrefix("Deploy Center admin overview, 2027-01-15") && rep.contains("Open critical alerts: 1"), "admin: the report as text")
    check(!rep.contains("@") && !rep.lowercased().contains("token"), "admin: no logins or keys in the report")
}

func runTeamDailyTests() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)   // Fri 2027-01-15 08:00 UTC
    let utc = TimeZone(identifier: "UTC")!, berlin = TimeZone(identifier: "Europe/Berlin")!
    check(TeamDaily.when(now.addingTimeInterval(-300), now: now, team: nil, device: utc, german: false).hasPrefix("7:55"), "daily: the US clock in English")
    check(TeamDaily.when(now.addingTimeInterval(-300), now: now, team: nil, device: utc, german: false).hasSuffix("AM · 5 min ago"), "daily: absolute and relative")
    check(TeamDaily.when(now.addingTimeInterval(-300), now: now, team: berlin, device: utc, german: true).hasPrefix("08:55 "), "daily: the team's zone")
    check(TeamDaily.when(now.addingTimeInterval(-300), now: now, team: berlin, device: utc, german: true).hasSuffix("· vor 5 min"), "daily: German")
    let list = [TeamDaily.Asking(id: "a", waitingSince: now.addingTimeInterval(-3600 * 5), risk: 0),
                TeamDaily.Asking(id: "b", waitingSince: now.addingTimeInterval(-3600 * 2), risk: 2),
                TeamDaily.Asking(id: "c", waitingSince: nil, risk: 2)]
    check(TeamDaily.sorted(list, now: now).map(\.id) == ["b", "a", "c"], "daily: approvals by risk × age, no time last")
    check(TeamDaily.confirms(typed: "  Shop-Web ", project: "shop-web") && !TeamDaily.confirms(typed: "", project: ""), "daily: typed name confirms")
    check(TeamDaily.confirms(typed: "3", count: 3) && !TeamDaily.confirms(typed: "2", count: 3), "daily: typed count confirms")
    check(TeamDaily.someoneElse(starter: "dev-two", me: "dev-one") == "Started by dev-two." && TeamDaily.someoneElse(starter: "Dev-One", me: "dev-one") == nil, "daily: someone else's deploy")
    check(TeamDaily.action(madeFor: "aaaaaaa1", headNow: "bbbbbbb2") == .openOnly, "daily: a notification for an older sha only opens (1484)")
    check(TeamDaily.action(madeFor: "aaaaaaa", headNow: "aaaaaaa1234") == .deploy && TeamDaily.action(madeFor: nil, headNow: "x") == .openOnly, "daily: same sha may deploy")
    let running = [TeamDaily.Running(project: "web", env: "Production", starter: "dev-two"), TeamDaily.Running(project: "api", env: "Production", starter: nil),
                   TeamDaily.Running(project: "blog", env: "Production", starter: "dev-two")]
    check(TeamDaily.byStarter(running).map(\.0) == ["?", "dev-two"] && TeamDaily.byStarter(running)[1].1.map(\.project) == ["blog", "web"], "daily: builds by starter")
    check(TeamDaily.conflict(running, project: "web", env: "production", me: "dev-one") != nil && TeamDaily.conflict(running, project: "web", env: "production", me: "dev-two") == nil, "daily: a conflict is someone else's")
    check(TeamDaily.reservation(project: "shop-web", minutes: 10, german: true).contains("in 10 min"), "daily: reservation")
    let before = [TeamDaily.Known(id: "1", name: "web"), TeamDaily.Known(id: "2", name: "api")]
    let after = [TeamDaily.Known(id: "1", name: "shop-web"), TeamDaily.Known(id: "2", name: "api"), TeamDaily.Known(id: "3", name: "new")]
    check(TeamDaily.newSince(after, before: before).map(\.id) == ["3"] && TeamDaily.newSince(after, before: nil).isEmpty, "daily: new projects, none on a first read")
    let ren = TeamDaily.renamed(after, before: before)
    check(ren.count == 1 && ren[0].from == "web" && ren[0].to == "shop-web", "daily: a rename by id")
    check(TeamDaily.carried(["web": "pinned", "api": "x"], renames: ren) == ["shop-web": "pinned", "api": "x"], "daily: the pin and role follow the id (1523)")
    check(TeamDaily.gone(kept: ["web", "api", "old"], now: after) == ["old", "web"], "daily: gone projects offered for cleanup")
    check(TeamDaily.idKey("vercel:prj_123")! == ("vercel", "prj_123") && TeamDaily.idKey("web") == nil, "daily: a key by id")
    check(TeamDaily.entryKey(platform: "Vercel", id: "prj_1", name: "web", keys: ["web", "vercel:prj_1"]) == "vercel:prj_1", "daily: the id wins over the name")
    check(TeamDaily.ambiguous(["a": ["web", "api"], "b": ["web"]]) == ["web"], "daily: names in two accounts")
    check(TeamDaily.contact(owner: "team-web") == "Contact: team-web" && TeamDaily.contact(owner: nil, escalation: ["dev-one"]) == "Contact: dev-one", "daily: contact")
    let d = TeamDaily.Day(approvalsOpen: 2, approvalsForMe: 1, exceptionsActive: 1, breakGlassToday: 1, freezeUntil: "Mon", nextWindow: "Tue 09:00")
    check(TeamDaily.handoverLines(d).count == 4 && TeamDaily.morningLine(d) != nil && TeamDaily.eveningLine(d) != nil, "daily: handover, morning, evening")
    check(TeamDaily.mondayCard(now: now, zone: utc, exceptionsEnding: 1, keysDue: 0, hygiene: 0) == nil, "daily: no Monday card on a Friday")
    check(TeamDaily.mondayCard(now: now.addingTimeInterval(3 * 86400), zone: utc, exceptionsEnding: 1, keysDue: 0, hygiene: 0)?.count == 1, "daily: the Monday card")
    let rc = TeamDaily.roleChanges(old: ["dev-one": "admin", "dev-two": "deployer"], new: ["dev-one": "admin", "dev-two": "observer", "dev-three": "deployer"])
    check(rc.map(\.login) == ["dev-three", "dev-two"], "daily: role changes")
    check(TeamDaily.rolling(percent: 25, stage: 2, stages: 4, state: "active") == "Rolling out: 25 % (stage 2 of 4)" && TeamDaily.rolling(percent: nil, stage: nil, stages: nil, state: nil) == nil, "daily: rolling release")
    check(TeamDaily.env("Preview") == .preview && TeamDaily.env("staging-eu") == .staging && TeamDaily.env("Production") == .production && TeamDaily.env("x", prPreview: true) == .preview, "daily: environment to rules")

    // The audit log's account label (1453–1457) and unclear starts (1480–1482).
    let at = now
    var text = ""
    text = AuditLog.appending(AuditLog.Entry(at: at, event: .deployStarted, platform: "Vercel", name: "web", detail: "", account: "Acme"), to: text) ?? ""
    text = AuditLog.appending(AuditLog.Entry(at: at, event: .deployStarted, platform: "Vercel", name: "blog", detail: "", account: "Other"), to: text) ?? ""
    let only = AuditLog.only(account: "Acme", in: text)
    check(only.contains("\"web\"") && !only.contains("blog") && !only.contains("Other"), "audit: the export of account A holds nothing of B (1455)")
    check(AuditLog.only(account: "", in: text).isEmpty, "audit: no label, no export")
    check(AuditLog.rows(text).map(\.account) == ["Acme", "Other"], "audit: the label in the rows")
    let rl = AuditLog.relabeled(from: "Acme", to: "Acme GmbH", at: at, platform: "iPhone")
    check(rl.event == .accountRelabeled && rl.detail.contains("Acme → Acme GmbH"), "audit: a relabel says old and new")
    let u = AuditLog.Entry(at: at, event: .unclear, platform: "Vercel", name: "web", detail: "connection lost", attempt: "a1b2-c3")
    let cl = AuditLog.clarifying(u, outcome: "started", at: at.addingTimeInterval(60))
    check(cl.attempt == "a1b2-c3" && cl.event == .clarified, "audit: the answer to an unclear start shares its attempt")
    check(AuditLog.line(u, prevLine: nil)?.contains("\"attempt\":\"a1b2-c3\"") == true, "audit: the attempt is written")
}
