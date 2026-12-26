// Open roadmap items: the header's local day. All names are made up.

import AppKit

@MainActor func suite_roadmap_r6a() {
    // "Today: N PRs merged · M live" counts both halves by the local day.
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 7200)!
    let now = Date(timeIntervalSince1970: 1_798_065_000)   // 2026-12-23 22:30 UTC, already the 24th at UTC+2
    func live(_ secondsBefore: Double, _ n: Int) -> JournalEntry {
        var e = JournalEntry(at: now.addingTimeInterval(-secondsBefore), platform: "vercel", name: "acme", result: "live", seconds: nil, detail: nil)
        e.prs = [ShippedPR(n: n, title: "x")]
        return e
    }
    expect("live today: the local day, not the UTC day", Shipped.liveToday([live(1200, 1), live(45_000, 2)], items: [], now: now, cal: cal), 1)

    expect("row: several deployers", Row.severalDeployers(among: ["alice", nil, "", "bob"]), true)
    expect("row: one deployer, however often", Row.severalDeployers(among: ["alice", "alice", nil, ""]), false)
    expect("row: nobody", Row.severalDeployers(among: [String?]()), false)
    expect("row: a teammate's deploy is named", Row.teamDeployer("alice", among: ["alice", "bob", nil]) ?? "-", "alice")
    expect("row: one person alone is not", Row.teamDeployer("alice", among: ["alice", "alice", nil, ""]) ?? "-", "-")

    // "Changed only" is remembered per tab.
    let tabs = TabFilter.setting(TabFilter.setting("", tab: "vercel", on: true), tab: "all", on: false)
    expect("filter per tab", [TabFilter.value(tabs, tab: "vercel", fallback: false), TabFilter.value(tabs, tab: "all", fallback: true),
                              TabFilter.value(tabs, tab: "render", fallback: true)], [true, false, true])
    expect("filter per tab: a new choice replaces the old", TabFilter.value(TabFilter.setting(tabs, tab: "vercel", on: false), tab: "vercel", fallback: true), false)

    // A dot on a settings tab where something is half set up.
    func half(_ routine: String?, _ token: Bool) -> Bool {
        SettingsText.needsLook(.claude, platforms: [], doctor: nil, autofix: AutofixReport(routine: routine, token: token, fires: []))
    }
    expect("settings dot: routine without token, token without routine", [half("r", false), half(nil, true)], [true, true])
    expect("settings dot: none when complete or not started", [half("r", true), half(nil, false)], [false, false])
    func general(_ denied: Bool) -> Bool { SettingsText.needsLook(.general, platforms: [], doctor: nil, autofix: nil, notificationsDenied: denied) }
    expect("settings dot: General when notifications are blocked", [general(true), general(false)], [true, false])

    // Platform tabs, dragged into another order.
    expect("tab order: dropped further left", TabOrder.moved(["a", "b", "c"], "c", onto: "a"), ["c", "a", "b"])
    expect("tab order: dropped further right", TabOrder.moved(["a", "b", "c"], "a", onto: "c"), ["b", "c", "a"])
    expect("tab order: unknown ids change nothing", TabOrder.moved(["a", "b"], "x", onto: "a"), ["a", "b"])
    expect("tab order: saved first, new ones after", TabOrder.apply(ProviderInfo.builtIn, ["render", "gone"]).map(\.id).first ?? "-", "render")

    // A cron job runs the newest commit by itself: nothing waits on it.
    let json = #"[{"id":"crn-1","name":"acme","type":"cron_job","paused":false,"auto":false,"deployable":false,"changed":true,"pendingCommits":107,"pendingPRs":107}]"#
    let cron = (try? Store.decode(.render, Data(json.utf8)))?.first
    expect("cron job: nothing waits", [cron?.hasNewCommits == false, (cron?.pendingPRs ?? 0) == 0], [true, true])
}
