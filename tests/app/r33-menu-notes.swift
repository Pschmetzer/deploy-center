// App tests: menu bar counter, live notes, away note, focus demo mode. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_r33_menu_notes() {
    expect("counter waiting", MenuBarSummary.counter(.waiting, waiting: 3, failed: 1, backlog: nil, freeBytes: nil) ?? "", "3")
    expect("counter nothing", MenuBarSummary.counter(.failed, waiting: 3, failed: 0, backlog: nil, freeBytes: nil) == nil, true)
    expect("counter critical", MenuBarSummary.counter(.critical, waiting: 3, failed: 2, backlog: nil, freeBytes: nil, critical: 1) ?? "", "1")
    expect("counter critical: none", MenuBarSummary.counter(.critical, waiting: 3, failed: 2, backlog: nil, freeBytes: nil) == nil, true)
    expect("counter total", MenuBarSummary.counter(.total, waiting: 3, failed: 2, backlog: nil, freeBytes: nil) ?? "", "5")
    expect("counter total none", MenuBarSummary.counter(.total, waiting: 0, failed: 0, backlog: nil, freeBytes: nil) == nil, true)
    expect("counter backlog", MenuBarSummary.counter(.backlog, waiting: 0, failed: 0, backlog: 21, freeBytes: nil) ?? "", "21")
    expect("free space under a gigabyte keeps a decimal", MenuBarSummary.freeText(400_000_000), L("0.4 GB", "0,4 GB"))
    expect("free space of many gigabytes is whole", MenuBarSummary.freeText(120_000_000_000), "120 GB")
    expect("failover is no failure", Item.isFailureState("failover"), false)
    expect("build_failed is a failure", Item.isFailureState("build_failed"), true)
    expect("counter claude", MenuBarSummary.counter(.claude, waiting: 0, failed: 0, backlog: nil, freeBytes: nil, claudeTokens: 1_234_567) ?? "", "1.2M")
    expect("counter claude: nothing yet", MenuBarSummary.counter(.claude, waiting: 0, failed: 0, backlog: nil, freeBytes: nil) == nil, true)
    expect("claude short", [ClaudeUsageDay.short(800), ClaudeUsageDay.short(45_600), ClaudeUsageDay.short(2_500_000_000)], ["800", "46k", "2.5G"])
    expect("counter disk", MenuBarSummary.counter(.disk, waiting: 0, failed: 0, backlog: nil, freeBytes: 12_500_000_000) ?? "", "12 GB")
    let now = Date(timeIntervalSince1970: 100_000)
    expect("last live in minutes", MenuBarSummary.lastLiveLine("atlas", at: now.addingTimeInterval(-240), now: now).contains("4 min"), true)

    let held = Notify.adding("b", to: [(now.addingTimeInterval(-700), "old"), (now.addingTimeInterval(-60), "a")], now: now)
    expect("batch keeps ten minutes", held.map(\.title), ["a", "b"])
    let note = Notify.batchNote((1...8).map { "p\($0)" })
    expect("batch newest first, the rest counted", note.body.hasPrefix("p8\n") && note.body.contains("2"), true)

    expect("away: nothing deployed, no note", AwayWatch.text(nil, waiting: 3) == nil, true)
    expect("away: waiting added", AwayWatch.text("x", waiting: 2)?.hasPrefix("x · ") == true, true)

    let d = UserDefaults(suiteName: testSuite("r33-focus"))!
    d.removePersistentDomain(forName: testSuite("r33-focus"))
    FocusRule.applyMask(true, d)
    expect("focus turns demo mode on", d.bool(forKey: "demoMode"), true)
    FocusRule.applyMask(false, d)
    expect("and off again", d.bool(forKey: "demoMode"), false)
    d.set(true, forKey: "demoMode"); FocusRule.applyMask(true, d); FocusRule.applyMask(false, d)
    expect("the person's own demo mode stays", d.bool(forKey: "demoMode"), true)
    d.removePersistentDomain(forName: testSuite("r33-focus"))

    expect("tip for a failed deploy", Tips.entry(failed: 1, backlog: 0, speedOn: false).action == .search("is:failed"), true)
    let start = Date(timeIntervalSince1970: 1_000_000)
    let first = Tips.firstWeek(start: start, hasCheckPath: false, hasBudget: false, autoOn: 0, on: start)
    let next = Tips.firstWeek(start: start, hasCheckPath: false, hasBudget: false, autoOn: 0, on: start.addingTimeInterval(86_400))
    expect("first week: a step, another the next day", first != nil && next != nil && first?.text != next?.text, true)
    expect("first week: over after seven days", Tips.firstWeek(start: start, hasCheckPath: false, hasBudget: false, autoOn: 3, on: start.addingTimeInterval(8 * 86_400)) == nil, true)
    expect("first week: nothing open, no step", Tips.firstWeek(start: start, hasCheckPath: true, hasBudget: true, autoOn: 0, on: start) == nil, true)
    expect("first week: not without a noted start", Tips.firstWeek(start: nil, hasCheckPath: false, hasBudget: false, autoOn: 1) == nil, true)
    expect("tip for a backlog", Tips.entry(failed: 0, backlog: 40, speedOn: false).text.contains("40"), true)
}
