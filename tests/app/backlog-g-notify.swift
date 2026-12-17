// App tests, backlog g: notifications, Shortcuts answers, the guard status and failure patterns.
// Called from tests/app/main.swift.

import Foundation

@MainActor func suite_backlog_g_notify() {
    // Patterns: generic exits last, numbers as whole words, up to two causes.
    expect("g: a specific cause beats exit status 1",
           ErrorPatterns.match("Error: Cannot find module 'x'\nexit status 1")?.id ?? "", "module")
    expect("g: status 137 is memory, not render-exit", ErrorPatterns.match("==> Exited with status 137")?.id ?? "", "memory")
    expect("g: status 1 is still render-exit", ErrorPatterns.match("==> Exited with status 1")?.id ?? "", "render-exit")
    expect("g: render-exit not on Vercel", ErrorPatterns.match("exit status 1", platform: "vercel") == nil, true)
    expect("g: two causes", ErrorPatterns.matches("ERR_PNPM_OUTDATED_LOCKFILE\nUnsupported engine").map(\.id), ["lockfile", "node"])
    expect("g: no generic second cause", ErrorPatterns.matches("Cannot find module 'x'\nexit status 1").map(\.id), ["module"])
    expect("g: peer deps", ErrorPatterns.match("npm error ERESOLVE unable to resolve dependency tree")?.id ?? "", "peer-deps")
    expect("g: command not found", ErrorPatterns.match("sh: line 1: next: command not found")?.id ?? "", "command-not-found")

    // Notifications: one rule for post and wouldShow, repeats wait out the quiet hours.
    let suite = "g-notify-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: suite)!
    defer { d.removePersistentDomain(forName: suite) }
    expect("g: allowed by default", Notify.allowed(key: nil, failed: false, d), true)
    FocusRule.store(FocusRule(keys: [], failuresOnly: true, since: Date()), d)
    expect("g: only failures holds a success", Notify.allowed(key: nil, failed: false, d), false)
    expect("g: a failure passes", Notify.allowed(key: nil, failed: true, d), true)
    d.set(false, forKey: "notifications")
    expect("g: switched off", Notify.allowed(key: nil, failed: true, d), false)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let noon = Date(timeIntervalSince1970: 12 * 3600)
    expect("g: repeat outside quiet hours", Int(Notify.repeatWait(3600, from: 22, to: 7, now: noon, calendar: cal)), 3600)
    expect("g: repeat waits for the end", Int(Notify.repeatWait(3600, from: 12, to: 15, now: noon, calendar: cal)), 3 * 3600)
    expect("g: snooze 15 min", Int(NotifyRouter.snoozeDelay("snooze15", now: noon, calendar: cal)), 900)
    expect("g: snooze 1 h", Int(NotifyRouter.snoozeDelay("snooze", now: noon, calendar: cal)), 3600)
    expect("g: snooze to tomorrow 08:00", Int(NotifyRouter.snoozeDelay("snoozeMorning", now: noon, calendar: cal)), 20 * 3600)

    // A click before its handler is set is not lost.
    let router = NotifyRouter()
    router.route(.open("shop"))
    let opened = Box<[String]>()
    router.onOpen = { opened.value = (opened.value ?? []) + [$0 ?? "-"] }
    router.flush()
    expect("g: early click delivered once", opened.value ?? [], ["shop"])

    // Shortcuts answers say how old the list is.
    let now = Date()
    expect("g: fresh list has no time", IntentStore.asOf([now], now: now), "")
    expect("g: old list names its time", IntentStore.asOf([now, now.addingTimeInterval(-600)], now: now).isEmpty, false)
    expect("g: nothing read", IntentStore.asOf([], now: now), "")

    // Guard: overdue only when on and the last run is over 90 minutes old.
    func status(_ json: String) -> GuardStatus? { try? JSONDecoder().decode(GuardStatus.self, from: Data(json.utf8)) }
    expect("g: remind default 30", Notify.remindMinutes(nil), 30)
    expect("g: remind 60", Notify.remindMinutes(60), 60)
    expect("g: remind never now", Notify.remindMinutes(0), 5)
    expect("g: remind capped", Notify.remindMinutes(99_999), 480)
    expect("g: remind picker snaps", SettingsChoice.snap(45, to: SettingsChoice.remindFailuresMinutes), 30)
    let at = Date(timeIntervalSince1970: 100_000)
    expect("g: guard overdue", status(#"{"enabled":true,"lastRun":90000}"#)?.overdue(now: at) != nil, true)
    expect("g: guard on time", status(#"{"enabled":true,"lastRun":99000}"#)?.overdue(now: at) == nil, true)
    expect("g: guard off", status(#"{"enabled":false,"lastRun":1}"#)?.overdue(now: at) == nil, true)
}
