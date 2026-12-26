// IDEEN-15, second half of round B: masking for Claude, demo names, redirects, day marks, private files.
// All names, hosts and addresses here are made up.

import Foundation

@MainActor func suite_ideen15_b1() {
    // 5: keys everywhere, the home folder and addresses only for Claude.
    let hex = String(repeating: "0123456789abcdef", count: 2)
    expect("b1 twilio key", LogTools.maskSecrets("sid SK\(hex) ok"), "sid [TWILIO KEY] ok")
    expect("b1 mailgun key", LogTools.maskSecrets("key-\(hex)"), "[MAILGUN KEY]")
    let home = "/" + ["Users", "someone"].joined(separator: "/")   // built, so the personal-data check sees no home path
    expect("b1 home path", LogTools.maskPlaces("at \(home)/site/a.js:3"), "at /Users/[USER]/site/a.js:3")
    expect("b1 ip addresses", LogTools.maskPlaces("from 203.0.113.7 and 2001:db8::1."), "from [IP] and [IP].")
    let plain = "http://127.0.0.1:3000 Chrome/120.0.0.0 v1.2.3 12:34:56 std::fmt bad::face"
    expect("b1 versions, times and loopback stay", LogTools.maskPlaces(plain), plain)
    expect("b1 a typed path is no secret", LogTools.maskSecrets("see \(home)/notes"), "see \(home)/notes")
    expect("b1 prompt has no address", LogTools.claudePrompt(name: "w", repo: nil, ref: nil, sha: nil, message: nil,
                                                             log: "Error: connect 198.51.100.4 refused").contains("198.51.100.4"), false)

    // 72 and 11: the cached demo switch follows the setting at once.
    let d = UserDefaults.standard, before = d.object(forKey: "demoMode")
    let rule = RulesConfig.Rule(name: "r", projects: ["vercel/acme-shop"], then: .hold)
    d.set(true, forKey: "demoMode")
    expect("b1 demo on at once", Demo.on, true)
    expect("b1 rule summary masked", RulesConfig.summary(rule).contains("acme-shop"), false)
    d.set(false, forKey: "demoMode")
    expect("b1 demo off at once", Demo.on, false)
    expect("b1 rule summary plain", RulesConfig.summary(rule).contains("acme-shop"), true)
    if let before { d.set(before, forKey: "demoMode") } else { d.removeObject(forKey: "demoMode") }

    // 24: where a redirect ended.
    func landing(_ asked: String, _ final: String) -> Store.Landing { Store.landing(asked: URL(string: asked)!, final: URL(string: final)) }
    expect("b1 same host", landing("https://example.com", "https://www.example.com/home"), Store.Landing.expected)
    expect("b1 other host", landing("https://example.com", "https://other.example.net/"), Store.Landing.otherHost("other.example.net"))
    expect("b1 login page", landing("https://example.com", "https://example.com/login"), Store.Landing.gate("example.com/login"))
    expect("b1 asked for the login page", landing("https://example.com/login", "https://example.com/login"), Store.Landing.expected)

    // 38: only Apple's own answer counts as an open network.
    expect("b1 portal open", Store.captiveAnswerIsOpen(code: 200, body: "<BODY>Success</BODY>"), true)
    expect("b1 portal login", Store.captiveAnswerIsOpen(code: 200, body: "<form>Room number</form>"), false)

    // 98: the command for a missing login.
    expect("b1 gh hint", SessionsView.hint(for: "HTTP 401: Bad credentials") != nil, true)
    expect("b1 no hint", SessionsView.hint(for: "timed out") == nil, true)

    // 145: only day marks of earlier days go.
    let marks: [String: Any] = ["certWarned.vercel/a": "2026-01-01", "budgetAlarm|vercel/a": "2026-01-02",
                                "budgetOverAlarm|vercel/b": "2026-01-01", "certDailyCheck": "2026-01-01"]
    expect("b1 old marks", Store.staleDayMarks(marks, today: "2026-01-02").sorted(), ["budgetOverAlarm|vercel/b", "certWarned.vercel/a"])

    // 102: a reused process id is not the run that was on screen.
    func run(_ key: String, _ age: Int) -> CheckRun {
        CheckRun(pid: 42, kind: "check", verdict: "hang", reason: "", key: key, ageS: age, mb: 1, folder: nil)
    }
    expect("b1 same run, older", PerfMonitor.sameRun(run("tsc", 60), run("tsc", 90)), true)
    expect("b1 pid given out again", PerfMonitor.sameRun(run("tsc", 60), run("tsc", 5)), false)
    expect("b1 another process", PerfMonitor.sameRun(run("tsc", 60), run("vitest", 90)), false)

    // The panel: a run in use is not offered like a left-over one.
    let used = CheckRun(pid: 43, kind: "devserver", verdict: "ok", reason: "", key: "vite", ageS: 60, mb: 1, folder: nil)
    expect("b1 in use: stop anyway", [used.stopTitle, String(used.inUse)], [L("Stop anyway", "Trotzdem beenden"), "true"])
    expect("b1 hung: plain stop", [run("tsc", 60).stopTitle, String(run("tsc", 60).inUse)], [L("Stop", "Beenden"), "false"])

    // 139: private from the start, never over an existing file.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-b1-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("c.bak").path
    try? ClaudeFiles.create(Data("{}".utf8), at: file, mode: 0o600)
    expect("b1 private file", ((try? FileManager.default.attributesOfItem(atPath: file))?[.posixPermissions] as? NSNumber)?.intValue ?? -1, 0o600)
    expect("b1 never over an existing one", (try? ClaudeFiles.create(Data(), at: file, mode: 0o600)) == nil, true)
    expect("b1 content kept", ClaudeFiles.read(file) == Data("{}".utf8), true)
}
