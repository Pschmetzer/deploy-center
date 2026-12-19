// Checks for the logic points of docs/IDEEN-74-ios-ui.md, part root. Called once from main.swift.

import Foundation

func runUI74RootChecks() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!; cal.firstWeekday = 2
    func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day, hour: h))! }

    // Insights: the month counts its failures.
    let recs = [DeployRecord(id: "1", state: "READY", at: d(2026, 12, 1)), DeployRecord(id: "2", state: "ERROR", at: d(2026, 12, 1, 13)),
                DeployRecord(id: "3", state: "READY", at: d(2026, 12, 3)), DeployRecord(id: "4", state: "ERROR", at: d(2026, 12, 4)),
                DeployRecord(id: "5", state: "READY", at: d(2025, 12, 30))]
    let m = DeployCalendar.month(of: d(2026, 12, 10), records: recs, calendar: cal)
    check(m.total == 4 && m.failed == 2, "ui74 root: month counts failures")
    check(m.countText == L("4 deploys, 2 failed", "4 Deploys, 2 fehlgeschlagen"), "ui74 root: month text with failures")
    let quiet = DeployCalendar.month(of: d(2026, 12, 10), records: [recs[0]], calendar: cal)
    check(quiet.failed == 0 && quiet.countText == L("1 deploy", "1 Deploy"), "ui74 root: month text without failures")

    // Insights: the busiest day's count, the years to pick, "3 of 25" per host (IDEEN-74 ui 1751, 1753, 1754).
    let st26 = Review.stats(recs, year: 2026, calendar: cal)
    check(st26.busiestCount == 2 && st26.busiest == d(2026, 12, 1, 0), "ui74 root: busiest day with its count")
    check(Recovery.years(recs, current: 2027, calendar: cal) == [2027, 2026, 2025], "ui74 root: review years, newest first, with the current one")
    check(Recovery.counts(Array(recs.prefix(4))) == (failed: 2, all: 4), "ui74 root: failed of all per host")
    check(Review.Stats(deploys: 1, failures: 0, busiest: nil, busiestWeekday: nil, cleanStreak: 1).text(year: 2026, recovery: nil)
          .contains(L("1 day", "1 Tag")), "ui74 root: one day, not one days")

    // Insights: "This year" uses only this year's records.
    let year = Review.inYear(recs + [DeployRecord(id: "6", state: "READY", at: nil)], year: 2026, calendar: cal)
    check(year.map(\.id) == ["1", "2", "3", "4"], "ui74 root: records filtered to the year, undated left out")
    check(Review.inYear([DeployRecord(id: "7", state: "READY", at: d(2025, 12, 31, 23), finishedAt: d(2026, 1, 1, 0))], year: 2026, calendar: cal).count == 1,
          "ui74 root: the finishing time decides the year")

    // Insights: the grade scale is explained.
    check(HealthGrade.scale.contains("E") && HealthGrade.scale.contains("F") && HealthGrade.scale.contains("50"), "ui74 root: grade scale names E and F")
    check(HealthGrade.letter(55) == "E", "ui74 root: grades themselves unchanged")

    // Hand-over: one likely cause per failed project.
    let note = HandoverNote.text(failed: ["shop-web", "api-core"], waiting: [], building: [], asOf: "9:00", cause: "old",
                                 causes: [("shop-web", "npm install failed"), ("api-core", "tests failed"), ("x", "")])
    check(note.contains("shop-web: npm install failed") && note.contains("api-core: tests failed") && !note.contains("old") && !note.contains("x: "),
          "ui74 root: hand-over lists a cause per project")
    check(HandoverNote.text(failed: ["shop-web"], waiting: [], building: [], asOf: "9:00", cause: "old").contains("old"), "ui74 root: hand-over keeps the single cause")
    check(!HandoverNote.text(failed: [], waiting: [], building: [], asOf: "9:00", causes: [("shop-web", "x")]).contains("shop-web"),
          "ui74 root: no causes when nothing is open")

    // What's new: data per version, only what is new.
    let list: [(version: String, text: String)] = [("0.9.0", "old"), ("0.10.0", "a"), ("0.10.0", "b"), ("0.11.0", "next")]
    check(WhatsNew.items(for: "0.10.0", from: list) == ["a", "b"], "ui74 root: whats new shows the current version")
    check(WhatsNew.items(for: "0.11.0", seen: "0.9.0", from: list) == ["a", "b", "next"], "ui74 root: whats new shows all since the last seen")
    check(WhatsNew.items(for: "0.11.0", seen: "0.11.0", from: list).isEmpty && WhatsNew.items(for: "0.1", from: list).isEmpty, "ui74 root: whats new empty when nothing is new")
    check(WhatsNew.newer("0.17.10", than: "0.17.9") && !WhatsNew.newer("0.17", than: "0.17.0") && !WhatsNew.newer("1.0", than: "1.1"), "ui74 root: versions compared by numbers")
    check(!WhatsNew.all.isEmpty && WhatsNew.all.allSatisfy { !$0.text.isEmpty }, "ui74 root: whats new has data")

    // Notes history: unread filter.
    var box = NoteInbox()
    box.add(noteId: "failed:a", text: "a", project: "a", at: d(2026, 12, 1))
    box.add(noteId: "live:b", text: "b", project: "b", at: d(2026, 12, 2))
    box.add(noteId: "live:c", text: "c", project: "c", at: d(2026, 12, 3))
    box.markRead(box.entries[0].id)
    check(box.filtered(kind: nil, unreadOnly: true).map(\.text) == ["b", "a"], "ui74 root: inbox unread only")
    check(box.filtered(kind: "live", unreadOnly: true).map(\.text) == ["b"] && box.filtered(kind: "live", unreadOnly: false).count == 2, "ui74 root: inbox live and unread")

    // Siri card: how many it leaves out.
    var p = PhoneProject(provider: .vercel, id: "prj_a", name: "shop-web")
    p.deployable = true; p.liveState = "READY"; p.latestState = "ERROR"; p.liveSha = "a"; p.headSha = "a"; p.liveAt = Date(timeIntervalSince1970: 1)
    let many = Array(repeating: p, count: 9)
    check(Spoken.cardOverflow(many) == 4 && Spoken.cardOverflowText(many) == L("and 4 more", "und 4 weitere"), "ui74 root: card says how many more")
    check(Spoken.cardOverflow(Array(many.prefix(5))) == 0 && Spoken.cardOverflowText(Array(many.prefix(5))) == nil, "ui74 root: card with five says nothing more")
    check(Spoken.cardOverflow(many, hideNames: true) == 0, "ui74 root: no overflow with hidden names")
    check(Spoken.cardRows(many).count + Spoken.cardOverflow(many) == 9, "ui74 root: rows plus overflow are all")

    // Layout: narrow windows stack too.
    typealias S = AdaptiveLayout.TextScale
    check(!AdaptiveLayout.stack(scale: .large, width: 768) && AdaptiveLayout.stack(scale: .large, width: 320), "ui74 root: Slide Over stacks")
    check(AdaptiveLayout.stack(scale: .xxxLarge, width: 375) && !AdaptiveLayout.stack(scale: .xxxLarge, width: 768), "ui74 root: largest standard size stacks below 400 pt")
    check(AdaptiveLayout.stack(scale: .accessibility1, width: 1024), "ui74 root: accessibility sizes always stack")
    let widths: [Double] = [300, 320, 339, 340, 375, 399, 400, 768, 1366]
    check(zip(S.allCases, S.allCases.dropFirst()).allSatisfy { a, b in widths.allSatisfy { !AdaptiveLayout.stack(scale: a, width: $0) || AdaptiveLayout.stack(scale: b, width: $0) } }
          && zip(widths, widths.dropFirst()).allSatisfy { w, v in S.allCases.allSatisfy { !AdaptiveLayout.stack(scale: $0, width: v) || AdaptiveLayout.stack(scale: $0, width: w) } },
          "ui74 root: larger text or a narrower window never stacks less")

    // MARK: Rest of the cloud points (835): a SHA, spoken
    check(Spoken.sha("a1b2c3d4e5") == "a 1 b 2 c 3 d" && Spoken.sha(" ABC ", length: 2) == "a b" && Spoken.sha("", length: 7).isEmpty && Spoken.sha("abc", length: -1).isEmpty,
          "ui74 root: SHA said character by character")
    check(Spoken.sha("a10", digitWords: true) == L("a one zero", "a eins null"), "ui74 root: SHA digits as words")
}
