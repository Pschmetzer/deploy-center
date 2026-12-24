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

    expect("row: a teammate's deploy is named", Row.teamDeployer("alice", among: ["alice", "bob", nil]) ?? "-", "alice")
    expect("row: one person alone is not", Row.teamDeployer("alice", among: ["alice", "alice", nil, ""]) ?? "-", "-")
}
