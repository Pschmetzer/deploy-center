// App tests for the core fixes (PR memory, tolerant decoding, PrivateFile, status alerts, backoff). Called from tests/app/main.swift.

import AppKit

private func tests_expect(_ name: String, _ got: Any, _ want: Any) { expect(name, got, want) }

/// Optional(x) prints as "Optional(x)": unwrapped first, so a got of String? equals a want of String.
private func unwrapped(_ x: Any) -> Any {
    let m = Mirror(reflecting: x)
    guard m.displayStyle == .optional else { return x }
    return m.children.first.map { unwrapped($0.value) } ?? "nil"
}

@MainActor func suite_core_c() {
    func expect(_ name: String, _ got: Any, _ want: Any) { tests_expect(name, unwrapped(got), unwrapped(want)) }
    // PRs: ordered memory keeps the newest 600, grouping from three notes, first run silent (memory only)
    let old = (0..<598).map { "k\($0)" }
    let mem = PRsNews.remember(old, ["a", "b", "c", "a"])
    expect("prs memory: capped at 600", mem.count, 600)
    expect("prs memory: newest kept, oldest dropped", mem.last == "c" && !mem.contains("k0") && mem.contains("k2"), true)
    expect("prs memory: no repeat", mem.filter { $0 == "a" }.count, 1)
    let two = [("conflict:r#1", "t1", ""), ("conflict:r#2", "t2", "")]
    expect("prs group: two stay single", PRsNews.grouped(two).count, 2)
    let three = two + [("merge:merged:r#3", "t3", "")]
    let g = PRsNews.grouped(three)
    expect("prs group: three become one", g.count, 1)
    expect("prs group: it covers all ids", g[0].ids.count, 3)
    let report = PRsReport(claude: nil, settings: nil, schedule: nil, summary: nil,
                           conflicts: [PRsReport.Row(repo: "o/r", pr: 1, title: "x", url: nil, state: nil, why: nil, key: nil)], events: nil, errors: nil)
    expect("prs news: seen conflict is not repeated", PRsNews.notes(report, seen: ["conflict:o/r#1"]).count, 0)
    expect("prs news: a new conflict is told", PRsNews.notes(report, seen: []).count, 1)
    // Only ready pull requests: the menu line, and with it "Resolve and merge now", must still be there.
    let onlyReady = PRsReport(claude: nil, settings: nil, schedule: nil,
                              summary: PRsReport.Summary(open: 5, conflicts: 0, unknown: 0, ready: 5, red: 0, behind: 0, resolving: 0, mergedToday: 0, resolvedToday: 0, failedToday: 0),
                              conflicts: nil, events: nil, errors: nil)
    expect("prs line: only ready ones still give a line", PRsNews.line(onlyReady), "PRs: " + L("5 ready to merge", "5 bereit zum Mergen"))

    // The last automatic pass: an error and a brake are told with their reason, a normal pass says nothing.
    var withRun = onlyReady
    withRun.lastRun = PRsReport.LastRun(at: nil, error: "GitHub said no\nmore", brake: nil)
    expect("prs last run: an error is told", PRsLastRun.line(withRun)?.failed, true)
    expect("prs last run: only its first line", PRsLastRun.line(withRun)?.text.contains("more") ?? true, false)
    withRun.lastRun = PRsReport.LastRun(at: nil, error: nil, brake: "swap 90 %")
    expect("prs last run: a brake is not a failure", PRsLastRun.line(withRun)?.failed, false)
    withRun.lastRun = PRsReport.LastRun(at: nil, error: nil, brake: nil)
    expect("prs last run: a normal pass says nothing", PRsLastRun.line(withRun) == nil, true)

    // Commits: a short sha equals its long form in both directions
    expect("same commit: short vs long", Item.sameCommit("abc1234", "abc1234def56"), true)
    expect("same commit: long vs short", Item.sameCommit("abc1234def56", "abc1234"), true)
    expect("same commit: different", Item.sameCommit("abc1234", "abd1234"), false)
    expect("same commit: empty never", Item.sameCommit("", "abc"), false)

    // Lax / lossy decoding
    let v = try? JSONDecoder().decode(VercelProject.self, from: Data(#"{"name":"demo","lastAt":"1700000000"}"#.utf8))
    expect("vercel project: only the name is a must", v?.name, "demo")
    expect("vercel project: a number as text counts", v?.lastAt, 1_700_000_000.0)
    expect("vercel project: missing auto is false", v?.auto, false)
    expect("vercel project: paused is read", (try? JSONDecoder().decode(VercelProject.self, from: Data(#"{"name":"demo","paused":true}"#.utf8)))?.paused, true)
    expect("vercel project: its checks are read", (try? JSONDecoder().decode(VercelProject.self, from: Data(#"{"name":"demo","staged":"dpl_1","stagedChecks":"failed"}"#.utf8)))?.stagedChecks, "failed")
    expect("vercel project: a staged build is read", (try? JSONDecoder().decode(VercelProject.self, from: Data(#"{"name":"demo","staged":"dpl_1"}"#.utf8)))?.staged, "dpl_1")
    expect("vercel project: no name is dropped", (try? JSONDecoder().decode(VercelProject.self, from: Data(#"{"auto":true}"#.utf8))) == nil, true)
    let lossy = try? decodeLossy(VercelProject.self, from: Data(#"[{"name":"a"},{"auto":1},{"name":"b"}]"#.utf8), label: "test json")
    expect("lossy list: broken rows skipped", lossy?.count, 2)
    expect("lossy list: dropped count is kept", DecodeStats.take("test json"), 1)
    let r = try? JSONDecoder().decode(RenderService.self, from: Data(#"{"id":"srv-1","name":"api"}"#.utf8))
    expect("render service: id and name suffice", r?.id, "srv-1")
    let n = try? JSONDecoder().decode(NightlyReport.self, from: Data(#"{"repos":[{"repo":"o/r"},{"x":1}]}"#.utf8))
    expect("nightly: missing fields tolerated", n?.repos.count, 1)
    expect("nightly: defaults", n?.scheduled, false)
    let ps = try? JSONDecoder().decode(PerfStatus.self, from: Data(#"{"time":100}"#.utf8))
    expect("perf status: only time is a must, a missing level is unknown (grey)", ps?.level, "unknown")
    expect("perf status: no time fails", (try? JSONDecoder().decode(PerfStatus.self, from: Data("{}".utf8))) == nil, true)
    let al = try? JSONDecoder().decode(AutoDeployAllowance.self, from: Data(#"{"platform":"Render","project":"x","expiresAt":"1767225600"}"#.utf8))
    expect("allowance: numeric string expiry", al?.expiresAt, Date(timeIntervalSince1970: 1_767_225_600))
    let tc = try? JSONDecoder().decode(TeamConfig.self, from: Data("{}".utf8))
    expect("team config: empty object decodes", tc?.sources.count, 0)

    // PrivateFile: 0600, and the sweep of old temp files
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-core-c-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let f = dir.appendingPathComponent("a.json")
    try? PrivateFile.write(Data("1".utf8), to: f)
    try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.path)
    try? PrivateFile.write(Data("2".utf8), to: f)
    let mode = (try? FileManager.default.attributesOfItem(atPath: f.path)[.posixPermissions] as? Int) ?? 0
    expect("private file: mode 0600 after replacing", mode, 0o600)
    let tmp = dir.appendingPathComponent(".a.json.X.tmp")
    FileManager.default.createFile(atPath: tmp.path, contents: Data())
    expect("sweep: a fresh temp file stays", PrivateFile.sweepTemp(in: [dir]), 0)
    expect("sweep: an old temp file goes", PrivateFile.sweepTemp(in: [dir], now: Date().addingTimeInterval(7200)), 1)
    expect("sweep: the real file stays", FileManager.default.fileExists(atPath: f.path), true)

    // A saved list that cannot be read is kept aside, so the next save cannot write over it (agent and deploy chats).
    let list = dir.appendingPathComponent("list.json")
    expect("saved list: none is nil", PrivateFile.load([String].self, from: list) == nil, true)
    try? PrivateFile.write(Data(#"["a"]"#.utf8), to: list)
    expect("saved list: read", PrivateFile.load([String].self, from: list), ["a"])
    try? Data("{broken".utf8).write(to: list)
    expect("saved list: unreadable is nil", PrivateFile.load([String].self, from: list) == nil, true)
    let aside = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix("list.json.unreadable-") }
    expect("saved list: the old file is kept aside", [aside.count, FileManager.default.fileExists(atPath: list.path) ? 1 : 0], [1, 0])

    // Status alerts
    let nr = try? JSONDecoder().decode(NightlyReport.self, from: Data(#"{"scheduled":true,"repos":[{"repo":"o/r","at":5,"newLeaks":2,"newFindings":1},{"repo":"o/b","at":5,"newLeaks":9,"code":"baseline"}]}"#.utf8))
    let notes = nr.map { StatusAlerts.nightly($0, seen: []) } ?? []
    expect("nightly alerts: leak and finding, baseline silent", notes.count, 2)
    expect("nightly alerts: told once", nr.map { StatusAlerts.nightly($0, seen: Set(notes.map(\.id))).count }, 0)
    let gs = try? JSONDecoder().decode(GuardStatus.self, from: Data(#"{"enabled":true,"lastActions":[{"at":1,"platform":"vercel","project":"p","action":"failed","error":"boom"},{"at":2,"platform":"vercel","action":"off"}],"allowances":[{"platform":"vercel","project":"*","expiresAt":1000}]}"#.utf8))
    expect("guard alerts: only failed actions", gs.map { StatusAlerts.guardFailures($0, seen: []).count }, 1)
    expect("guard alerts: expiry inside 10 minutes", gs.map { StatusAlerts.expiring($0, seen: [], now: Date(timeIntervalSince1970: 500)).count }, 1)
    expect("guard alerts: not yet", gs.map { StatusAlerts.expiring($0, seen: [], now: Date(timeIntervalSince1970: 100)).count }, 0)
    expect("guard alerts: not after the end", gs.map { StatusAlerts.expiring($0, seen: [], now: Date(timeIntervalSince1970: 1500)).count }, 0)

    // Follow back-off, retry delays, thermal
    expect("backoff: normal", Store.backoffSeconds(base: 6, misses: 2), 6)
    expect("backoff: from 5 misses 30 s", Store.backoffSeconds(base: 6, misses: 5), 30)
    expect("backoff: from 10 misses a minute", Store.backoffSeconds(base: 15, misses: 10), 60)
    expect("retry: first after 25 s", Store.retryDelay(attempt: 0), 25)
    expect("retry: doubles", Store.retryDelay(attempt: 2), 100)
    expect("retry: gives up after 5", Store.retryDelay(attempt: 5), 0)
    expect("thermal: serious doubles", PollPace.thermalDoubles(.serious), true)
    expect("thermal: fair does not", PollPace.thermalDoubles(.fair), false)

    // Wait reasons, error patterns, token age, accounts
    expect("wait: approvals", WaitReason.text(.init(approvals: 2))?.contains("2") ?? false, true)
    let answer = try! JSONDecoder().decode(TeamAsk.self, from: Data("""
    {"project":"web","need":2,"ready":false,"sha":"aaaa1111","have":[{"user":"dev-two","via":"review"}],"phone":null}
    """.utf8))
    expect("wait: only the missing approvals are counted", [answer.missing, answer.covers("aaaa1111") ? 1 : 0, answer.covers("bbbb2222") ? 1 : 0], [1, 1, 0])
    expect("wait: one of two given", WaitReason.text(.init(approvals: 2, approvalRead: answer)), WaitReason.text(.init(approvals: 1, approvalRead: TeamAsk(need: 1, ready: false))))
    expect("wait: unknown does not claim that they are missing", WaitReason.text(.init(approvals: 1)) != WaitReason.text(.init(approvals: 1, approvalRead: TeamAsk(need: 1, ready: false))), true)
    let approved = TeamAsk(need: 2, ready: true)
    expect("wait: approved, so the rule behind it shows again", WaitReason.text(.init(holdRule: "x", approvals: 2, approvalRead: approved)), WaitReason.text(.init(holdRule: "x")))
    expect("wait: approved, the rule button too", WaitReason.fix(.init(holdRule: "x", approvals: 2, approvalRead: approved)), WaitReason.Fix.rules)
    expect("wait: opens at", WaitReason.text(.init(freezeClosed: true, opensAt: "16:00"))?.contains("16:00") ?? false, true)
    expect("wait: speed", WaitReason.text(.init(speedDeploys: true)) != WaitReason.text(.init(speedDeploys: true, commitFailed: true)), true)
    expect("wait: rule button", WaitReason.fix(.init(holdRule: "x")), WaitReason.Fix.rules)
    expect("wait: freeze button beats rule", WaitReason.fix(.init(freezeClosed: true, holdRule: "x")), WaitReason.Fix.window)
    let fr = try? JSONDecoder().decode(FreezeReply.self, from: Data(#"{"rules":[{"from":"00:00","to":"23:59"}]}"#.utf8))
    expect("freeze: opens at the end of the rule", fr?.opensAt(now: Date(), calendar: .current), "23:59")
    expect("pattern: render no open port", ErrorPatterns.match("==> No open ports detected on 0.0.0.0")?.id, "render-port")
    expect("pattern: missing build script", ErrorPatterns.match("npm error Missing script: \"build\"")?.id, "missing-script")
    expect("token age: reset forgets the host", TokenAge.reset(["render": 1, "render.off": 2, "vercel": 3], id: "render"), ["vercel": 3.0])
    expect("keys: quotes refused", Accounts.cleanKey("a'b") == nil, true)
    expect("providers: switched off at launch", ProviderInfo.withOff(ProviderInfo.builtIn, off: ["render"]).first { $0.id == "render" }?.enabled, false)
}
