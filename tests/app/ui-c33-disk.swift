// IDEEN-33 welle2: growth since yesterday.

import Foundation

func suite_ui_c33_disk() {
    let now = Date(timeIntervalSince1970: 10_000_000)
    let t = Int(now.timeIntervalSince1970)
    let day = [DiskWeekly.Snapshot(t: t - 24 * 3600, kb: ["a": 100_000, "b": 100_000])]
    expect("since yesterday: only what grew",
           DiskWeekly.sinceYesterday(now: ["a": 300_000, "b": 100_000], snapshots: day, at: now)?.map(\.id).joined() ?? "nil", "a")
    expect("since yesterday: no reading, no answer", "\(DiskWeekly.sinceYesterday(now: ["a": 1], snapshots: [], at: now) == nil)", "true")
    var list: [DiskWeekly.Snapshot] = []
    for h in stride(from: 0, through: 36, by: 1) { list = DiskWeekly.adding(["a": h], to: list, now: now.addingTimeInterval(Double(h) * 3600)) }
    expect("disk readings: hourly calls still keep older ones", "\(list.map { $0.kb["a"] ?? -1 })", "[0, 12, 24, 36]")
}
