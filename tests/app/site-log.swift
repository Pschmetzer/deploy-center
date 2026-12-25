// App tests: the site log with several projects at once, the 30-day limit against `keep`, and uptime
// by time. Called from tests/app/main.swift.

import Foundation

/// Off the main actor, as the checks run.
private func noteAtOnce(_ names: [String], now: Date) {
    DispatchQueue.concurrentPerform(iterations: names.count * 10) { i in
        let n = i % names.count
        // Answers ten minutes apart: none is merged.
        SiteLog.note(names[n], up: n % 2 == 0, at: now.addingTimeInterval(Double(100 - i / names.count) * -600), code: 200 + n)
    }
}

@MainActor func suite_site_log() {
    let d = UserDefaults.standard
    let names = (1...4).map { "vercel/site-log-test-\($0)-\(UUID().uuidString)" }
    defer { for n in names { d.removeObject(forKey: SiteLog.key + "." + n) } }
    let now = Date()
    let at = { (ago: Double) in now.addingTimeInterval(-ago) }

    noteAtOnce(names, now: now)
    let lists = names.map { SiteLog.load($0) }
    expect("site log: every project keeps its own list", lists.map { Set($0.compactMap(\.code)) }, (0..<4).map { Set([200 + $0]) })
    expect("site log: and its own answers", lists.map { Set($0.map(\.ok)) }, [true, false, true, false].map { Set([$0]) })

    // A watch asks every minute: one check, which remembers when it began.
    d.removeObject(forKey: SiteLog.key + "." + names[0])
    for minute in 0...600 { SiteLog.note(names[0], up: true, at: at(Double(700 - minute) * 60)) }
    SiteLog.note(names[0], up: false, at: at(99 * 60))
    let watch = SiteLog.checks(names[0], now: now)
    expect("site log: a watch is one check and the failure after it", watch.count, 2)
    expect("site log: the run keeps its start", watch.first.map { Int($0.t - ($0.from ?? $0.t)) } ?? 0, 600 * 60)
    expect("site log: one failed answer after ten hours up", (SiteLog.uptime(watch) ?? 0) > 0.99, true)

    // The age limit and `keep`: each cuts on its own.
    let day = 86_400.0, t = now.timeIntervalSince1970
    let aged = [SiteLog.Check(t: t - 31 * day, ok: false), SiteLog.Check(t: t - 29 * day, ok: true)]
    expect("site log: older than 30 days goes", SiteLog.trim(aged, now: now).map(\.ok), [true])
    let many = (0..<(SiteLog.keep + 5)).map { SiteLog.Check(t: t - Double(SiteLog.keep + 5 - $0) * 600, ok: true) }
    let kept = SiteLog.trim(many, now: now)
    expect("site log: keep cuts within the 30 days", "\(kept.count) \(kept.first == many[5])", "\(SiteLog.keep) true")
    let long = SiteLog.trim([SiteLog.Check(t: t - 60, ok: true, from: t - 40 * day)], now: now)
    expect("site log: a run is counted from the 30-day limit on", long.first?.from ?? 0, t - 30 * day)

    // Without `from` (older entries) the weights are as before.
    expect("uptime: by time, not by answers", SiteLog.uptime([SiteLog.Check(t: 0, ok: true), SiteLog.Check(t: 900, ok: false), SiteLog.Check(t: 1_200, ok: true)]) ?? 0, 0.8)
}
