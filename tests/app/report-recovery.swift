// App tests: the recovery time of the period report. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_report_recovery() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ hoursAgo: Double, _ name: String, _ result: String) -> JournalEntry {
        JournalEntry(at: now.addingTimeInterval(-hoursAgo * 3600), platform: "vercel", name: name, result: result, seconds: nil, detail: nil)
    }
    // shop: two failures in a row, one outage of 80 minutes. blog: still failing. docs: a rollback alone.
    let list = [at(10, "shop", "failed"), at(9.5, "shop", "failed"), at(10 - 80.0 / 60, "shop", "live"),
                at(5, "blog", "failed"), at(4, "docs", "rollback"), at(24 * 9, "old", "failed")]
    let r = PeriodReport.make(list, days: 7, now: now)
    expect("report recovery: one recovered, one open", "\(r.recovered) \(r.openFailures)", "1 1")
    expect("report recovery: from the first failure", Int((r.recoverySeconds ?? 0).rounded()), 4800)
    expect("report recovery: written as deploys recovery does", [45.0, 720, 4800, 187_200].map(ReportBody.timeText), ["45 s", "12 m", "1 h 20 m", "2 d 4 h"])
    expect("report recovery: the line under it", ReportBody.recoveryDetail(typical: true, open: 1) ?? "-", L("typical · 1 open", "typisch · 1 offen"))
    let json = (try? JSONSerialization.jsonObject(with: r.json()) as? [String: Any]) ?? [:]
    let recovery = json["recovery"] as? [String: Any]
    expect("report recovery: in the JSON", "\(recovery?["recovered"] ?? "-") \(recovery?["open"] ?? "-") \(recovery?["medianSeconds"] ?? "-")", "1 1 4800")
    let quiet = PeriodReport.make([at(1, "shop", "live")], days: 7, now: now)
    expect("report recovery: no failure, no figure", "\(quiet.recovered) \(quiet.openFailures) \(quiet.recoverySeconds == nil)", "0 0 true")
}
