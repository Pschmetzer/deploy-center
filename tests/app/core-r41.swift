// IDEEN-41: singular texts and file-name days.
import Foundation

@MainActor func suite_core_r41() {
    func row(_ days: Int) -> RuntimesReport.Row {
        let j = "{\"platform\":\"vercel\",\"name\":\"shop-web\",\"repo\":\"me/shop\",\"runtime\":\"node\",\"version\":\"20\",\"eol\":\"2026-04-30\",\"daysLeft\":\(days),\"state\":\"warn\"}"
        return try! JSONDecoder().decode(RuntimesReport.Row.self, from: Data(j.utf8))
    }
    expect("r41 runtimes: 1 day", RuntimesReport.line(row(1)), L("Node 20 – support ends in 1 day (2026-04-30)", "Node 20 – Support endet in 1 Tag (2026-04-30)"))
    expect("r41 runtimes: ended 1 day ago", RuntimesReport.line(row(-1)), L("Node 20 – support ended 1 day ago (2026-04-30)", "Node 20 – Support seit 1 Tag beendet (2026-04-30)"))
    expect("r41 runtimes: today", RuntimesReport.line(row(0)), L("Node 20 – support ends today (2026-04-30)", "Node 20 – Support endet heute (2026-04-30)"))
    expect("r41 runtimes: many days", RuntimesReport.line(row(9)), L("Node 20 – support ends in 9 days (2026-04-30)", "Node 20 – Support endet in 9 Tagen (2026-04-30)"))
    expect("r41 bundled: 1 build", CostExtras.bundledText(prs: 2, builds: 1),
           L("Delivered bundled in 7 days: 2 PRs in 1 build, about 1 build saved", "Gebündelt geliefert in 7 Tagen: 2 PRs in 1 Build, etwa 1 Build gespart"))
    expect("r41 send all: 1 session", SessionControlText.sendAllSummary(total: 1, failed: []),
           L("Queued for 1 session. ", "Für 1 Sitzung vorgemerkt. ") + SessionControlText.waitingNote)
    let item = "{\"path\":\"/tmp/x\",\"name\":\"x\",\"repoName\":\"x\",\"branch\":\"main\",\"changed\":1,\"unpushed\":0,\"idleHours\":3,\"session\":\"\",\"title\":\"\",\"class\":\"stranded\"}"
    if let i = try? JSONDecoder().decode(StrandedReport.Item.self, from: Data(item.utf8)) {
        expect("r41 stranded: 1 file", StrandedText.what(i), L("1 file", "1 Datei"))
        expect("r41 stranded: not rescued, no note", StrandedText.rescuedNote(i), "")
    }
    let resc = "{\"path\":\"/tmp/x\",\"name\":\"x\",\"repoName\":\"x\",\"branch\":\"main\",\"changed\":1,\"unpushed\":0,\"idleHours\":3,\"session\":\"\",\"title\":\"\",\"class\":\"stranded\",\"rescued\":{\"branch\":\"rescue/x\",\"pr\":\"https://example.test/pr/1\",\"newSince\":true}}"
    if let i = try? JSONDecoder().decode(StrandedReport.Item.self, from: Data(resc.utf8)) {
        expect("r41 stranded: rescued with new changes", StrandedText.rescuedNote(i), L(" – rescued, pull request open, new changes since", " – gerettet, PR offen, seitdem Neues"))
        expect("r41 stranded: pull request address", StrandedText.prURL(i)?.absoluteString ?? "", "https://example.test/pr/1")
    }
    var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
    let d = cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12))!
    expect("r41 file day is Gregorian", localDay(d), "2026-12-14")
}
