// The report window's figures (app/Report.swift): the period, the one before, build minutes, savings, CSV.
import Foundation

func suite_period_report() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func e(_ hoursAgo: Double, _ name: String, _ result: String, _ s: Double?) -> JournalEntry {
        JournalEntry(at: now.addingTimeInterval(-hoursAgo * 3600), platform: "vercel", name: name, result: result, seconds: s, detail: nil)
    }
    let list = [e(2, "atlas", "live", 120), e(5, "atlas", "live", 300), e(6, "atlas", "failed", 60), e(10, "nova", "forced", 90),
                e(30, "nova", "rollback", nil), e(12, "nova", "skipped", 999), e(200, "atlas", "live", 600), e(400, "old", "live", 6000),
                e(3, "=calc", "live", 30)]
    let r = PeriodReport.make(list, days: 7, now: now)
    expect("report: deploys in the week", r.deploys, 6)
    expect("report: failures", r.failed, 1)
    expect("report: rollbacks", r.rollbacks, 1)
    expect("report: build minutes of live, forced and failed", r.buildMinutes, 10.0)
    expect("report: the week before", [r.previousDeploys, Int(r.previousBuildMinutes)], [1, 10])
    expect("report: slowest first, failures left out", r.slowest.map(\.seconds), [300.0, 120.0, 90.0, 30.0])
    expect("report: projects by deploys", r.projects.map(\.name), ["atlas", "nova", "=calc"])
    expect("report: a month reaches further", PeriodReport.make(list, days: 30, now: now).deploys, 8)
    let csv = r.csv()
    expect("report: csv header", csv.components(separatedBy: "\n").first ?? "", "project,platform,deploys,failures,build_minutes")
    expect("report: csv row", csv.contains("\"atlas\",\"vercel\",3,1,8.0"), true)
    expect("report: csv defuses a formula", csv.contains("\"'=calc\""), true)
    expect("report: an empty journal is empty", PeriodReport.make([], days: 7, now: now).isEmpty, true)

    let ledgerJSON = """
    {"since":"2026-01-01","days":30,"method":"m","total":{"skipped":3},"projects":[
     {"platform":"vercel","name":"atlas","pushes":5,"builds":2,"skipped":3,"usdPerBuild":0.5,
      "skippedPushes":[{"day":"2027-01-14","sha":"a"},{"day":"2027-01-15","sha":"b"},{"day":"2026-12-01","sha":"c"}]},
     {"platform":"vercel","name":"nova","pushes":1,"builds":1,"skipped":0,"skippedPushes":[]}]}
    """
    // now is 2027-01-15 08:00 UTC: the week holds the 14th and the 15th, not December.
    if let ledger = try? JSONDecoder().decode(LedgerReport.self, from: Data(ledgerJSON.utf8)) {
        let s = PeriodReport.saved(ledger, from: now.addingTimeInterval(-7 * 86400), to: now)
        expect("report: skipped builds in the week", s.0, 2)
        expect("report: their price", s.1 ?? -1, 1.0)
        let unpriced = ledgerJSON.replacingOccurrences(of: "\"usdPerBuild\":0.5,", with: "")
        if let l2 = try? JSONDecoder().decode(LedgerReport.self, from: Data(unpriced.utf8)) {
            expect("report: no price, no sum", PeriodReport.saved(l2, from: now.addingTimeInterval(-7 * 86400), to: now).1 == nil, true)
        } else { expect("report: the unpriced ledger decodes", false, true) }
    } else { expect("report: the ledger decodes", false, true) }
    expect("report: a duration", ReportBody.duration(125), "2m 5s")
}
