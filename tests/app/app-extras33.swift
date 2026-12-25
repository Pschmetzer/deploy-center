// IDEEN-33 app-extras.
import Foundation

@MainActor func suite_extras33_data() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("extras33-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let f = dir.appendingPathComponent("perf.json")
    try? Data("{\"shed\": true,".utf8).write(to: f)
    var c = QuitAppsConfig(); c.enabled = true
    expect("33 perf.json with a typo is not written", QuitApps.save(c, to: f), false)
    expect("33 perf.json with a typo stays", (try? String(contentsOf: f, encoding: .utf8)) ?? "", "{\"shed\": true,")
    try? Data("{\"shed\": true}".utf8).write(to: f)
    expect("33 perf.json is written", QuitApps.save(c, to: f), true)
    expect("33 perf.json keeps other keys", (try? String(contentsOf: f, encoding: .utf8))?.contains("\"shed\":true") ?? false, true)
    expect("33 helper plural", QuitApps.helpersStopped(1).contains("(s)") || QuitApps.helpersStopped(1) == QuitApps.helpersStopped(2), false)
}

@MainActor func suite_extras33_news() {
    func item(_ n: String) -> StrandedReport.Item {
        StrandedReport.Item(path: "/tmp/\(n)", name: n, repoName: "shop", branch: "b", changed: 1, unpushed: 0, idleHours: 5, session: "", title: "", class: "archived")
    }
    expect("33 stranded: nothing new, no note", StrandedText.note([]) == nil, true)
    expect("33 stranded: one folder by name", StrandedText.note([item("alpha")])?.body.hasPrefix("alpha:") ?? false, true)
    let many = StrandedText.note(["a", "b", "c", "d", "e"].map(item))?.body ?? ""
    expect("33 stranded: three names and how many more", many.hasPrefix("a, b, c ") && many.contains(" 2 "), true)
}

@MainActor func suite_extras33_perf() {
    let s = try! JSONDecoder().decode(PerfStatus.self, from: Data(#"{"time":1000,"level":"green"}"#.utf8))
    expect("33 perf: fresh figures", PerfMonitor.outdated(s, now: Date(timeIntervalSince1970: 1100)), false)
    expect("33 perf: old figures", PerfMonitor.outdated(s, now: Date(timeIntervalSince1970: 1200)), true)
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("extras33-\(UUID().uuidString).jsonl")
    defer { try? FileManager.default.removeItem(at: f) }
    let old = String(repeating: "{\"t\":1}\n", count: 20000)
    try? Data((old + "{\"t\":5000}\n{\"t\":5060}\n").utf8).write(to: f)
    expect("33 perf history: the tail of a long file", PerfHistory.read(f, minutes: 60, now: Date(timeIntervalSince1970: 5100)).map(\.t), [5000, 5060])
}

@MainActor func suite_extras33_settings() {
    expect("33 window: one-digit hour", [DeployWindowConfig.validTime("9:00"), DeployWindowConfig.validTime("9:5")], [true, false])
    var w = DeployWindowConfig(deny: [.init(days: ["fri"], from: "9:00", to: "15:00")]); w = w.normalized
    expect("33 window: written with two digits", w.deny[0].from ?? "", "09:00")
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 0)!
    expect("33 window: date key", DeployWindowSettings.dateKey(Date(timeIntervalSince1970: 0), calendar: cal), "1970-01-01")
    var r = RulesConfig(); r.rules = [.init(name: "a"), .init(name: "b")]
    r.move(r.rules[0].id, by: 1); r.move(r.rules[0].id, by: -1)
    expect("33 rules: order", r.rules.map(\.name), ["b", "a"])
    expect("33 repo care: unknown stamp stays", RepoCareView.ranText("soon"), "soon")
}

@MainActor func suite_extras33_texts() {
    let wk = 604800.0, n0 = 1_000_000_000.0
    expect("40 forecast: other windows have none", ClaudeLimitText.forecast(key: "five_hour", utilization: 0.5, resetsAt: n0 + 3600, now: n0) == nil, true)
    expect("40 forecast: first hours of a week are too early", ClaudeLimitText.forecast(key: "seven_day", utilization: 0.1, resetsAt: n0 + wk - 3600, now: n0) == nil, true)
    let calm = ClaudeLimitText.forecast(key: "seven_day", utilization: 0.4, resetsAt: n0 + wk / 2, now: n0) ?? ""
    expect("40 forecast: slow use lasts", calm.contains("lasts") || calm.contains("reicht"), true)
    let out = ClaudeLimitText.forecast(key: "seven_day", utilization: 0.8, resetsAt: n0 + wk / 2, now: n0) ?? ""
    expect("40 forecast: fast use runs out before the reset", out.contains("runs out") || out.contains("leer"), true)
    expect("40 forecast: used up says when it is back", ClaudeLimitText.forecast(key: "seven_day", utilization: 1, resetsAt: n0 + wk / 2, now: n0) != nil, true)
    let json = #"{"email":"someone@example.com","signedIn":true,"limit":{"unifiedWindows":{"seven_day":{"utilization":0,"resetsAt":2000000000}}}}"#
    let c = try! JSONDecoder().decode(PRsReport.Claude.self, from: Data(json.utf8))
    let line = ClaudeLimitText.line(c)
    expect("33 footer: no e-mail address", line.contains("@"), false)
    expect("33 footer: what the percentage is", line.contains("0 % used") || line.contains("0 % verbraucht"), true)
    let two = #"{"signedIn":true,"limit":{"unifiedWindows":{"seven_day":{"utilization":0},"five_hour":{"utilization":0.5}}}}"#
    let both = ClaudeLimitText.windows(try! JSONDecoder().decode(PRsReport.Claude.self, from: Data(two.utf8)))
    expect("footer tooltip: every limit window", both.split(separator: "\n").count, 2)
    let n = NightlyReport(scheduled: true, at: "03:00", fix: false, skip: [], review: nil, reviewDay: nil, maxScans: 1, pathMissing: [], lastRun: 5, failing: ["o/shop"], repos: [])
    expect("33 nightly: the failed repo is named", NightlySettings.summary(n, at: 5).contains("o/shop"), true)
}

@MainActor func suite_rollback_preview() {
    let j = #"{"known":true,"started":false,"target":{"id":"d1","sha":"0123456789abcdef","ageSeconds":7200}}"#
    let l = RollbackPreview.line(Data(j.utf8)) ?? ""
    expect("51 rollback preview: commit, deploy and age", l.contains("0123456") && l.contains("d1") && (l.contains("2 h") || l.contains("2 Std.")), true)
    expect("51 rollback preview: a host that cannot say ahead has none", RollbackPreview.line(Data(#"{"known":false,"target":null}"#.utf8)) == nil, true)
    expect("51 rollback preview: garbage is nil", RollbackPreview.line(Data("x".utf8)) == nil && RollbackPreview.line(nil) == nil, true)
    let s = RollbackPreview.shown(Data(j.utf8), platform: "vercel", key: "vercel/shop")
    expect("rollback: the shown deploy is the one sent", Store.rollbackTarget(s.target(for: "vercel/shop")), ["d1"])
    expect("rollback: never another project's", s.target(for: "render/shop") == nil, true)
    expect("rollback: the line as a paragraph, only for its project", s.paragraph(for: "vercel/shop").hasPrefix("\n\n") && s.paragraph(for: "render/shop").isEmpty, true)
    expect("rollback: Coolify takes the commit", RollbackPreview.shown(Data(j.utf8), platform: "coolify", key: "k").target ?? "", "0123456789abcdef")
    expect("rollback: nothing shown, nothing sent", Store.rollbackTarget(nil) + Store.rollbackTarget("-x"), [])
    expect("plan: held to the commit on screen", DeployLater.arguments("vercel:shop", time: "18:00", seen: "0123456789"),
           ["deploy-at", "vercel:shop", "18:00", "--yes", "--sha", "0123456789"])
    expect("plan: unknown head, no pin", DeployLater.arguments("vercel:shop", time: "18:00", seen: nil), ["deploy-at", "vercel:shop", "18:00", "--yes"])
}

@MainActor func suite_codex_nothing_found() {
    func result(_ status: String) -> CodexScanResult {
        CodexScanResult(at: nil, findings: nil, repos: [.init(repo: nil, status: status, error: nil, findings: nil)])
    }
    expect("codex: a read repo without findings is clean", CodexScanText.nothingFound(result("scanned")).contains("bugs") || CodexScanText.nothingFound(result("scanned")).contains("Bugs"), true)
    expect("codex: nothing read is no all-clear", CodexScanText.nothingFound(result("unchanged")) != CodexScanText.nothingFound(result("scanned")), true)
}

@MainActor func suite_window_reminder() {
    expect("50 reminder: closed to open with a waiting project", WindowReminder.opened(wasDenied: true, nowDenied: false, waitingProjects: 2), true)
    expect("50 reminder: first look says nothing", WindowReminder.opened(wasDenied: nil, nowDenied: false, waitingProjects: 2), false)
    expect("50 reminder: nothing waits", WindowReminder.opened(wasDenied: true, nowDenied: false, waitingProjects: 0), false)
    expect("50 reminder: still closed", WindowReminder.opened(wasDenied: true, nowDenied: true, waitingProjects: 2), false)
}

@MainActor func suite_day_close() {
    let a = JournalEntry(platform: "Vercel", name: "shop", result: "live", seconds: nil, detail: "")
    let b = JournalEntry(platform: "Vercel", name: "shop", result: "live", seconds: nil, detail: "")
    let c = JournalEntry(platform: "Render", name: "api", result: "failed", seconds: nil, detail: "")
    let cleanup = JournalEntry(platform: "cli", name: "disk", result: "live", seconds: nil, detail: "")
    let d = DayClose.day([a, b, c, cleanup])
    expect("48 day close: each project once", d, DayClose.Day(live: ["shop"], failed: ["api"]))
    expect("48 day close: empty day says none", DayClose.text(DayClose.Day(live: [], failed: [])).contains("none") || DayClose.text(DayClose.Day(live: [], failed: [])).contains("keine"), true)
}
