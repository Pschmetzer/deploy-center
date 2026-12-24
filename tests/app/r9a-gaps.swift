// Round r9a: test gaps the roadmap names. All names and keys are made up; dates and time zones are
// fixed, nothing is asked over the network.

import AppKit
import Foundation

private func utc(_ zone: String = "UTC") -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: zone) ?? .gmt
    return c
}

private func line(_ at: Double, _ name: String = "shop", _ result: String = "live", _ detail: String? = nil) -> JournalEntry {
    JournalEntry(at: Date(timeIntervalSince1970: at), platform: "vercel", name: name, result: result, seconds: nil, detail: detail)
}

@MainActor func suite_r9aGaps() {
    r9aFilesAndKeys()
    r9aLogosAndText()
    r9aConfigs()
    r9aJournalFigures()
    r9aSmallRules()
    r9aClipboard()
    r9aTrim()
}

@MainActor private func r9aFilesAndKeys() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-r9a-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("a/b/c.json")
    try? PrivateFile.write(Data("1".utf8), to: file)
    expect("private file: missing folders are made", (try? String(contentsOf: file, encoding: .utf8)) ?? "", "1")
    let left = (try? FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)) ?? []
    expect("private file: no temp file stays", left, ["c.json"])

    let service = "app.deploycenter.test.\(UUID().uuidString)"
    defer { MacSecret.set(service, "") }
    expect("keychain: saved", MacSecret.set(service, "made-up-one"), true)
    expect("keychain: read back", MacSecret.get(service) ?? "", "made-up-one")
    expect("keychain: update", MacSecret.set(service, "made-up-two"), true)
    expect("keychain: the new one", MacSecret.get(service) ?? "", "made-up-two")
    expect("keychain: an empty value deletes", MacSecret.set(service, "") && MacSecret.get(service) == nil, true)
}

@MainActor private func r9aLogosAndText() {
    func allowed(_ s: String) -> Bool { URL(string: s).map { LogoCache.allowed($0) } ?? false }
    expect("logo: a public site", allowed("https://shop.example/i.png"), true)
    expect("logo: no http", allowed("http://shop.example/i.png"), false)
    expect("logo: no carrier-grade NAT", allowed("https://100.64.1.1/i.png"), false)
    expect("logo: no IPv6 literal", allowed("https://[::ffff:127.0.0.1]/i.png"), false)
    expect("logo: a loopback address does not resolve public", LogoCache.resolvesPublic("127.0.0.1"), false)
    expect("logo: nor a mapped one", LogoCache.resolvesPublic("::ffff:127.0.0.1"), false)
    expect("logo: nor 100.64/10", LogoCache.resolvesPublic("100.64.0.9"), false)
    expect("logo: the touch icon comes first",
           LogoCache.iconLinks(in: #"<link rel="icon" href="/i.ico"><LINK rel="apple-touch-icon" href='/t.png'><link rel="stylesheet" href="/s.css">"#),
           ["/t.png", "/i.ico"])

    let blocks = MarkdownText.blocks("# Title\n- item\n```\nlet a = `b`\n")
    expect("markdown: a fence never closed is code", blocks.map(\.code), [false, true])
    expect("markdown: its text", blocks.last?.text ?? "", "let a = `b`\n")

    expect("claude: node versions", ["v20.11.1", "20", "", "v18.0"].map { ClaudeLink.majorVersion($0) ?? -1 }, [20, 20, -1, 18])
    expect("claude: an old model name stays as it is", ClaudeAI.modelName("claude-3-5-sonnet-20241022"), "claude-3-5-sonnet-20241022")
    expect("claude: an unknown name stays", ClaudeAI.modelName("other-model"), "other-model")
}

@MainActor private func r9aConfigs() {
    let old = Data(#"{"mcpServers":{"deploy-center":{"command":"x","args":["a"],"env":{"DEPLOYS_CONFIG":"/tmp/c"}}}}"#.utf8)
    let merged = try? ClaudeConfig.merge(old, entry: ["command": "node", "args": ["server.mjs", "--flag"], "env": ["DEPLOYS_BIN": "d"]])
    let root = merged.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    let entry = (root?["mcpServers"] as? [String: Any])?["deploy-center"] as? [String: Any]
    let env = entry?["env"] as? [String: Any]
    expect("claude config: a variable added by hand stays", env?["DEPLOYS_CONFIG"] as? String ?? "", "/tmp/c")
    expect("claude config: the app's variable is set", env?["DEPLOYS_BIN"] as? String ?? "", "d")

    let rules = Data(#"{"rules":[{"name":"r","then":"later","when":{"minAgeDays":1.5}}]}"#.utf8)
    let text = (try? RulesConfig.parse(rules).encoded(over: rules)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    expect("rules: an unknown action is written back", text.contains("\"later\""), true)
    expect("rules: a decimal age is written back", text.contains("1.5"), true)

    let window = Data(#"{"deny":[{"days":["sat"],"moon":"full"}]}"#.utf8)
    let written = (try? DeployWindowConfig.parse(window).encoded(over: window)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    expect("window: a key the app does not know stays in its rule", written.contains("\"moon\""), true)
}

@MainActor private func r9aJournalFigures() {
    // 1,800,000,000 is Friday 2027-01-15, 08:00 UTC.
    let one = [line(1_800_000_000)]
    expect("grid: weekday and hour in UTC", JournalStats.grid(one, calendar: utc())[6]?[8]?.all ?? 0, 1)
    expect("grid: the hour of the calendar's zone", JournalStats.grid(one, calendar: utc("Africa/Cairo"))[6]?[10]?.all ?? 0, 1)

    let month = [line(1_800_000_000), line(1_800_000_100, "shop", "failed"), line(1_790_000_000)]
    let report = JournalStats.monthReport(month, month: Date(timeIntervalSince1970: 1_800_000_000), calendar: utc())
    expect("month report: only that month", report.contains("- " + L("Deploys: 2", "Deploys: 2")), true)
    expect("month report: failures", report.contains("- " + L("Failed: 1", "Fehlgeschlagen: 1")), true)

    let back = JournalStats.dora([line(0, "shop", "failed"), line(100, "shop", "rollback"), line(200)], days: 7)
    expect("dora: the rollback is the recovery, not a second failure", Int(((back.failRate ?? 0) * 100).rounded()), 33)
    expect("dora: restored at the rollback", back.restoreMedian ?? 0, 100.0)
    let two = JournalStats.dora([line(0, "a", "failed"), line(10, "b", "failed"), line(100, "a"), line(210, "b")], days: 7)
    expect("dora: two projects down at once are timed apart", two.restoreMedian ?? 0, 150.0)

    expect("cause: ids and versions do not split a cause",
           JournalStats.cause("ES2022 on node20 123e4567-e89b-12d3-a456-426614174000") ?? "",
           JournalStats.cause("ES2023 on node18 99999999-e89b-12d3-a456-426614174999") ?? "-")

    let formula = Journal.csv([line(0, "=1+1")])
    expect("csv: a cell is never a formula", formula.contains("\"'=1+1\""), true)
}

@MainActor private func r9aSmallRules() {
    expect("light: 80 % of the budget is green", CostInsights.light(month: 80, budget: 100)?.rawValue ?? "", "green")
    expect("light: the budget itself is yellow", CostInsights.light(month: 100, budget: 100)?.rawValue ?? "", "yellow")
    expect("light: above it is red", CostInsights.light(month: 100.1, budget: 100)?.rawValue ?? "", "red")
    let costs = try? JSONDecoder().decode(Costs.self, from: Data(#"{"days":[],"projects":[{"name":"shop","build":5,"builds":3}]}"#.utf8))
    let nameless = costs.map { CostInsights.report($0, budget: 0, today: "2026-11-02", names: false) } ?? ""
    expect("cost report without names", nameless.contains("| #1 |") && !nameless.contains("shop"), true)

    expect("axis: a day of the month", CostsSheet.axisLabel("2026-03-05", first: false), "5")
    expect("axis: the first of a month names it", CostsSheet.axisLabel("2026-03-01", first: false) != "1", true)
    expect("axis: the first bar names its month", CostsSheet.axisLabel("2026-03-05", first: true) != "5", true)
    expect("axis: not a date", CostsSheet.axisLabel("nope", first: true), "pe")

    expect("owner/repo: forms", ["git@github.com:acme/shop.git", "https://github.com/acme/shop/tree/main", "acme/Büro",
                                 "https://gitlab.com/acme/shop", "https://bitbucket.org/acme/shop", "-x/shop"].map { TeamSettings.ownerRepo($0) ?? "-" },
           ["acme/shop", "acme/shop", "acme/Büro", "-", "-", "-"])

    let checks = [SiteLog.Check(t: 0, ok: true), SiteLog.Check(t: 3600, ok: false)]
    expect("uptime: each check counts for its time", SiteLog.uptime(checks) ?? 0, 0.5)
    expect("uptime: checks older than 30 days go",
           SiteLog.trim(checks, now: Date(timeIntervalSince1970: 30 * 86_400 + 1800)).count, 1)

    let seen = TokenAge.update(["vercel": 100], signedIn: ["vercel": false], now: Date(timeIntervalSince1970: 200))
    let again = TokenAge.update(seen, signedIn: ["vercel": true], now: Date(timeIntervalSince1970: 300))
    expect("token age: one failed check keeps the count", again["vercel"] ?? 0, 100.0)

    let berlin = utc("Europe/Berlin")
    let night = berlin.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 0, minute: 30)) ?? Date()
    expect("quiet hours: the night the clocks go forward is an hour shorter",
           QuietDigest.seconds(until: 7, now: night, calendar: berlin), 19_800.0)

    let now = Date(timeIntervalSince1970: 1_800_000_000), cal = utc()
    let monday = (WeekGoals.mondayStart(now, calendar: cal) ?? now).timeIntervalSince1970
    expect("week: Monday 00:00 counts, the minute before does not",
           WeekGoals.thisWeek([line(monday), line(monday - 60)], now: now, calendar: cal), 1)
    expect("week: exactly the goal is the last one", WeekGoals.state(count: 3, goal: 3) == .last, true)
    expect("idle: an empty journal", WeekGoals.idle([], now: now).isEmpty, true)

    let stamps = ["2000000000", "2000000000000", "\"2033-05-18T03:33:20Z\""].map { stamp -> Double in
        let json = Data("{\"platform\":\"vercel\",\"project\":\"shop\",\"expiresAt\":\(stamp)}".utf8)
        return (try? JSONDecoder().decode(GuardStatus.Allowance.self, from: json))?.expiresAt ?? 0
    }
    expect("allowance: seconds, milliseconds and ISO 8601", stamps, [2e9, 2e9, 2e9])

    expect("qr: a text too long for a code", PhoneQRSheet.make(String(repeating: "x", count: 5000)) == nil, true)

    let key = "ghp_" + String(repeating: "a", count: 36)
    let cut = LogTools.filesBlock([String(repeating: "f", count: 390) + " " + key])
    expect("mask: a key on the cut is not half shown", cut.contains("aaaa"), false)
    expect("mask: an author is not a key", LogTools.maskSecrets("author: Anna"), "author: Anna")

    expect("slug: umlauts stay", ErrorHelp.slug("Schlüssel prüfen: „ja“"), "schlüssel-prüfen-ja")

    let doctor = try? JSONDecoder().decode(Doctor.self, from: Data(
        #"{"jq":true,"githubCli":true,"githubLoggedIn":true,"renderKey":true,"curl":true,"jobsMissing":["jq"]}"#.utf8))
    let health = Health.checks(doctor, budget: Store.Budget(remaining: 500, limit: 5000, reset: 600), on: [], now: Date(timeIntervalSince1970: 0))
    expect("health: exactly a tenth of the budget is enough", health.first { $0.id == "ghbudget" }?.ok == true, true)
    expect("health: no word on perl when the script says nothing", health.contains { $0.id == "perl" }, false)
    expect("health: a tool the jobs miss", health.first { $0.id == "jobs" }?.ok == false, true)

    let guardJSON = Data(#"{"enabled":true,"allowances":[{"platform":"vercel"},{"platform":"vercel","project":"shop","expiresAt":2000000000}]}"#.utf8)
    expect("guard: a broken allowance is left out, the others stay",
           (try? JSONDecoder().decode(GuardStatus.self, from: guardJSON))?.allowances.count ?? 0, 1)

    let month = Data(#"{"days":0,"projects":[{"name":"shop","pushes":4,"activeDays":2,"usdPerBuild":1}]}"#.utf8)
    expect("what if: no span is counted as a month", (try? JSONDecoder().decode(SimulateReport.self, from: month))?.whatIf(perDay: 1).builds ?? 0, 2.0)
}

@MainActor private func r9aTrim() {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("dc-r9a-\(UUID().uuidString)/journal.jsonl")
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let lines = (1...600).map { "{\"n\":\($0)}" }.joined(separator: "\n") + "\n"
    try? PrivateFile.write(Data(lines.utf8), to: file)
    expect("journal: trimming keeps the newest lines", Journal.trim(file, keep: 500) ?? 0, 500)
}

@MainActor private func r9aClipboard() {
    let pb = NSPasteboard.general
    let before = pb.string(forType: .string)
    let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    Pasteboard.copy("made-up-code", concealed: true)
    expect("clipboard: a key is marked concealed", pb.types?.contains(concealed) == true, true)
    PhoneQRSheet.clearClipboard("something else")
    expect("clipboard: only the own code is cleared", pb.string(forType: .string) ?? "", "made-up-code")
    PhoneQRSheet.clearClipboard("made-up-code")
    expect("clipboard: the own code goes", pb.string(forType: .string) ?? "", "")
    Pasteboard.copy("plain")
    expect("clipboard: other text is not marked", pb.types?.contains(concealed) == true, false)
    pb.clearContents()
    if let before { pb.setString(before, forType: .string) }
}
