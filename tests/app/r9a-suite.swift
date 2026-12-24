// Round r9a: roadmap leftovers. All names are made up; nothing real is called.

import AVFoundation
import Foundation
import Security

@MainActor func suite_r9a() {
    suite_r9aGaps()
    r9aTimeChoices()
    r9aErrorHelp()
    r9aKeychainAge()
    r9aWriteLevel()
    r9aBackup()
    r9aWeekHistory()
    let breaking = Details.Commit(sha: "a", full: nil, url: "https://github.com/acme/shop/commit/abc", msg: "feat!: new login", author: "ann", bot: false, at: 0, pr: 4)
    let speed = Details.Commit(sha: "b", full: nil, url: nil, msg: "perf: faster list", author: nil, bot: false, at: 0, pr: nil)
    expect("release notes: breaking first, PR link, thanks", LogTools.releaseNotes(name: "web", commits: [speed, breaking]),
           "## web\n\n### " + L("Breaking changes", "Inkompatible Änderungen") + "\n- new login ([#4](https://github.com/acme/shop/pull/4)) – ann\n\n### "
           + L("Performance", "Leistung") + "\n- faster list\n\n" + L("Thanks to ", "Danke an ") + "ann")
    let answers = (1...20).map { SiteLog.Check(t: Double($0), ok: true, ms: $0 * 10) }
    expect("p95: the 19th of 20 answers", SiteLog.p95(answers) ?? 0, 190)
    expect("p95: one answer", SiteLog.p95([answers[0]]) ?? 0, 10)
    expect("p95: nothing measured", SiteLog.p95([]) == nil, true)
    expect("allow one hour: the call", Store.allowHourArgs(item(named: "shop")) ?? [], ["autodeploy", "allow", "vercel", "shop", "1"])
    expect("allow one hour: never a name read as an option", Store.allowHourArgs(item(named: "--all")) == nil, true)
    expect("digest: the same title is counted",
           QuietDigest.note(["1|api is live: a", "2|web failed", "3|api is live: b"], neutral: false).body, "2× api is live\nweb failed")
    expect("speech: no stored rate is the system's", SpeechPrefs.rate(0) == AVSpeechUtteranceDefaultSpeechRate, true)
    expect("speech: a rate stays in range", SpeechPrefs.rate(9) == AVSpeechUtteranceMaximumSpeechRate, true)
}

@MainActor private func r9aBackup() {
    let names = ["c.json", "c.json.bak-20260102-090000", "c.json.bak-20260105-090000", "other.json.bak-20260109-090000"]
    expect("claude backup: the newest of this file", ClaudeConfig.newestBackup(of: "c.json", in: names) ?? "-", "c.json.bak-20260105-090000")
    expect("claude backup: none", ClaudeConfig.newestBackup(of: "x.json", in: names) ?? "-", "-")
}

@MainActor private func r9aWriteLevel() {
    func level(_ s: String) -> String { McpWriteLevel.read(Data(s.utf8))?.rawValue ?? "-" }
    expect("claude writes: no rule is everything", level("{}"), "on")
    expect("claude writes: the rule", level(#"{"writes":"preview"}"#), "preview")
    expect("claude writes: a damaged file is off", level(#"{"damaged":true,"writes":"off"}"#), "off")
    expect("claude writes: no answer", level("nonsense"), "-")
    expect("claude writes: more is asked for", McpWriteLevel.on.allowsMore(than: .preview), true)
    expect("claude writes: less is not", McpWriteLevel.off.allowsMore(than: .preview), false)
}

@MainActor private func r9aKeychainAge() {
    let made = Date(timeIntervalSince1970: 100), changed = Date(timeIntervalSince1970: 200)
    expect("key age: the change date counts",
           KeychainAge.date([kSecAttrCreationDate as String: made, kSecAttrModificationDate as String: changed]) == changed, true)
    expect("key age: else the creation date", KeychainAge.date([kSecAttrCreationDate as String: made]) == made, true)
    expect("key age: the Render count starts at the key's date", KeychainAge.seeded(["render": 500], render: made)["render"] ?? 0, 100.0)
    expect("key age: nothing is added for a key not seen", KeychainAge.seeded([:], render: made).isEmpty, true)
}

@MainActor private func r9aErrorHelp() {
    func anchor(_ message: String) -> String { ErrorHelp.url(for: message, german: false)?.fragment ?? "" }
    expect("help: a missing module", anchor("Error: Cannot find module 'left-pad'"), "module-not-found")
    expect("help: a full disk", anchor("ENOSPC: no space left on device"), "enospc-no-space-left-on-device")
    expect("help: a refused login", anchor("-> HTTP 403 Forbidden"), "http-401--403")
    expect("help: the Render key keeps its own section", anchor("HTTP 401 (the Render key is wrong or expired)"),
           "---http-401-the-render-key-is-wrong-or-expired-deploys-render-set-key")
}

@MainActor private func r9aTimeChoices() {
    expect("time choices: half hours of a day", TimeChoices.list(end: false, current: nil).count, 48)
    expect("time choices: an end may be 24:00", TimeChoices.list(end: true, current: nil).last ?? "", "24:00")
    expect("time choices: a time of the file stays", Array(TimeChoices.list(end: false, current: "00:15").prefix(3)), ["00:00", "00:15", "00:30"])
}

@MainActor private func r9aWeekHistory() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let entries = [0.0, 7.0].map { days in
        JournalEntry(at: now.addingTimeInterval(-days * 86_400), platform: "vercel", name: "web", result: "live", seconds: nil, detail: nil)
    }
    expect("weekly history: oldest first, the running week last", WeekGoals.history(entries, count: 3, now: now, calendar: cal), [0, 1, 1])
}
