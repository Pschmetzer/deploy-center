// IDEEN-15, round C2. All names are made up.
import Foundation

@MainActor func suite_ideen15_c2() {
    let row = SessionsReport.Row(repo: "acme/app", branch: "claude/fix:1", state: "stuck", title: nil, pr: 7, url: nil,
                                 session: nil, began: nil, ended: nil, minutes: nil, idleMinutes: 40)
    let note = SessionNote.parse("sessions-" + SessionsNews.key(row))
    expect("c2 session note", note == SessionNote(repo: "acme/app", branch: "claude/fix:1"), true)
    expect("c2 done note is no session note", SessionNote.parse("sessions-done-1700000000") == nil, true)
    expect("c2 pr search", note?.searchURL?.host ?? "", "github.com")

    let d = UserDefaults(suiteName: testSuite("ideen15-c2"))!
    d.removePersistentDomain(forName: testSuite("ideen15-c2"))
    SessionMute.add("acme/app", d); SessionMute.add("acme/app", d)
    expect("c2 muted once", SessionMute.all(d), ["acme/app"])
    SessionMute.remove("acme/app", d)
    expect("c2 unmuted", SessionMute.all(d).isEmpty, true)

    expect("c2 rollback sound", NotifySound.of(category: NotifyRouter.rollbackCategory, id: "x") == .rollback, true)
    expect("c2 batch is live", NotifySound.of(category: nil, id: Notify.batchId) == .live, true)
    d.set(false, forKey: NotifySound.failed.key)
    expect("c2 failed silent", NotifySound.on(category: NotifyRouter.failedCategory, id: "x", d), false)
    expect("c2 reminder keeps sound", NotifySound.on(category: nil, id: "daily-reminder", d), true)

    expect("c2 allowance id", AllowanceReason.id(platform: "all", project: "--all"), "all:*")
    expect("c2 reminder in", AllowanceReason.fireIn(expiresAt: 2000, now: 500) ?? 0, 600.0)
    expect("c2 too late for a reminder", AllowanceReason.fireIn(expiresAt: 1000, now: 500) == nil, true)

    d.set(15, forKey: "refreshMinutes"); d.set(true, forKey: "compactRows")
    let export = Data(#"{"deployCenterSettings":1,"files":{}}"#.utf8)
    let file = SettingsTransfer.merged(export, preferences: SettingsTransfer.preferences(d)) ?? Data()
    d.removePersistentDomain(forName: testSuite("ideen15-c2"))
    expect("c2 options applied", SettingsTransfer.apply(file, to: d) >= 2, true)
    expect("c2 bool kept", d.bool(forKey: "compactRows"), true)
    expect("c2 protected never travels", SettingsTransfer.keys.contains("demoMode"), false)
    expect("c2 other file refused", SettingsTransfer.merged(Data("{}".utf8), preferences: [:]) == nil, true)
    let preset = TaskPreset(id: "p1", name: "Morning", blocks: ["a"], model: "", at: "08:30")
    let withPresets = SettingsTransfer.merged(export, preferences: [:], presets: [preset]) ?? Data()
    SettingsTransfer.apply(withPresets, to: d)
    expect("c2 presets travel", SettingsTransfer.savedPresets(d) == [preset], true)
    d.removePersistentDomain(forName: testSuite("ideen15-c2"))

    expect("c2 deploy-at time", PlannedDeploy.argument(Date(timeIntervalSince1970: 0), zone: TimeZone(identifier: "UTC")!), "1970-01-01 00:00")
    let planned = PlannedDeploy(platform: "vercel", name: "acme", at: 0)
    expect("c2 folded heading names the plan", PlannedDeploy.title(planned).contains(uiTimeOrDay(Date(timeIntervalSince1970: 0))), true)
    expect("c2 folded heading without a plan", PlannedDeploy.title(nil).contains(":"), false)

    Accounts.markActive(host: "render", label: "nobody", d)
    expect("c2 no stale account", Accounts.stale("render", d) == nil, true)
    d.removePersistentDomain(forName: testSuite("ideen15-c2"))
}
