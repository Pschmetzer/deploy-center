// Tests from the improvement list (143, 144, 147, 282, 285, 290, 141).
import Foundation

@MainActor func suite_ideen_mac2() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let morning = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: 86_400) + 3_600)
    expect("ideen: tonight from the morning is today", DeployLater.next(now: morning, calendar: cal).tomorrow, false)
    expect("ideen: at the hour itself it is tomorrow", DeployLater.next(now: morning.addingTimeInterval(3_600 * Double(DeployLater.hour - 1)), calendar: cal).tomorrow, true)

    expect("ideen: thousands dot", ContentView.parseBudget("1.000"), 1000.0 as Double?)
    expect("ideen: decimal comma", ContentView.parseBudget("0,5"), 0.5 as Double?)
    expect("ideen: both marks", ContentView.parseBudget("1,234,567.89"), 1_234_567.89 as Double?)
    expect("ideen: full width digits are refused", ContentView.parseBudget("１２"), nil as Double?)

    expect("ideen: quiet over midnight", Notify.quiet(hour: 2, from: 22, to: 7), true)
    expect("ideen: not quiet at noon", Notify.quiet(hour: 12, from: 22, to: 7), false)
    expect("ideen: from equals to is never", Notify.quiet(hour: 3, from: 3, to: 3), false)

    expect("ideen: a switch is not a number", SettingsTransfer.fits(true, like: 1), false)
    expect("ideen: a number is not a switch", SettingsTransfer.fits(1, like: true), false)
    expect("ideen: a fraction is no whole number", SettingsTransfer.fits(1.5, like: 1), false)

    for bad in ["http://example.com/a.png", "https://localhost/a", "https://10.0.0.1/a", "https://127.0.0.1/a", "https://host.internal/a", "https://[::ffff:127.0.0.1]/a"] {
        expect("ideen: logo refused \(bad)", LogoCache.allowed(URL(string: bad)!), false)
    }

    // A cell that would be read as a formula starts with a quote mark.
    let e = JournalEntry(at: Date(timeIntervalSince1970: 0), platform: "vercel", name: "=cmd", result: "live", seconds: 1, detail: "a\nb")
    let csv = Journal.csv([e])
    expect("ideen: no formula", csv.contains("\"'=cmd\""), true)

    // The nudge switch keeps the file's other keys.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ideen-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    setenv("DEPLOYS_CONFIG", dir.path, 1)
    defer { unsetenv("DEPLOYS_CONFIG"); try? FileManager.default.removeItem(at: dir) }
    try? Data("{\"other\": 1}".utf8).write(to: NudgeSetting.url)
    expect("nudge: never run", [NudgeSetting.everRun(["enabled": true]), NudgeSetting.everRun(["lastRun": 5])], [false, true])
    expect("nudge: the task asks first", NudgeSetting.taskText.contains("deploys desktop-sessions nudge due"), true)
    if NudgeSetting.url.path.hasPrefix(dir.path) {
        expect("ideen: saved", NudgeSetting.save(false), true)
        expect("ideen: other key stays", (try? String(contentsOf: NudgeSetting.url, encoding: .utf8))?.contains("other") ?? false, true)
    }
}

@MainActor func suite_ideen_mac3() {
    // A muted project is silent, except for what is urgent.
    let d = UserDefaults(suiteName: testSuite("ideen-mute"))!
    Notify.toggleMuted("vercel/atlas", d)
    expect("ideen: muted", Notify.allowed(key: "vercel/atlas", failed: true, d), false)
    expect("ideen: urgent gets through", Notify.allowed(key: "vercel/atlas", failed: true, urgent: true, d), true)
    Notify.toggleMuted("vercel/atlas", d)
    expect("ideen: unmuted", Notify.allowed(key: "vercel/atlas", failed: true, d), true)
    Notify.toggleFailuresOnly("vercel/atlas", d)
    expect("ideen: failures only", [Notify.allowed(key: "vercel/atlas", failed: false, d), Notify.allowed(key: "vercel/atlas", failed: true, d)], [false, true])
    Notify.toggleFailuresOnly("vercel/atlas", d)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    Notify.mute("vercel/atlas", days: 1, d, now: now)
    expect("ideen: muted until the date", Notify.allowed(key: "vercel/atlas", failed: true, d, now: now), false)
    expect("ideen: back after it", Notify.allowed(key: "vercel/atlas", failed: true, d, now: now.addingTimeInterval(2 * 86400)), true)
    Notify.mute("vercel/atlas", days: nil, d, now: now)
    expect("ideen: mute ended by hand", Notify.allowed(key: "vercel/atlas", failed: true, d, now: now), true)
}

func suite_settings_transfer_patterns() {
    let export = Data(#"{"deployCenterSettings":1}"#.utf8)
    let saved = [ErrorPatterns.Saved(needle: "disk full", title: "Disk", command: "df -h")]
    guard let doc = SettingsTransfer.merged(export, preferences: [:], patterns: saved) else { expect("patterns: merged", false, true); return }
    expect("patterns: they travel", SettingsTransfer.patterns(doc), saved)
    expect("patterns: the preview shows the command", SettingsTransfer.previewLines(doc).contains("df -h"), true)
    let bad = Data(#"{"deployCenterSettings":1,"customErrorPatterns":[{"needle":"ab","title":"x","command":""},{"needle":"fine text","title":"T","command":5}]}"#.utf8)
    expect("patterns: a wrong shape is dropped", SettingsTransfer.patterns(bad), [])
    let merged = SettingsTransfer.mergedPatterns(saved: saved, imported: [ErrorPatterns.Saved(needle: "disk full", title: "New", command: "")])
    expect("patterns: the same text is replaced", merged.map(\.title), ["New"])
}
