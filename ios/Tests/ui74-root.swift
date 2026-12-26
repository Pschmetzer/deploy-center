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

/// Section D of docs/IDEEN-74-ios-ui.md: links, the first shown project, the undo bar.
func runUI74FrameChecks() {
    func link(_ s: String) -> AppLink? { AppLink.parse(URL(string: s)!) }
    check(link("deploycenter://settings") == .settings(nil) && link("deploycenter://settings/keys") == .settings(SettingsPart.keys)
          && link("deploycenter://settings/notifications") == .settings(SettingsPart.notifications) && link("deploycenter://settings/nope") == .settings(nil),
          "ui74 frame: settings and their parts")
    check(link("deploycenter://inbox") == .history && link("deploycenter://history") == .history && link("deploycenter://recent") == .recent
          && link("deploycenter://insights") == .insights && link("deploycenter://reload") == .reload, "ui74 frame: harmless pages")
    check(link("deploycenter://deploy?key=vercel:prj_a") == .deploy("vercel:prj_a") && link("deploycenter://deploy") == .deploy(nil)
          && link("deploycenter://deploy?key=") == .deploy(nil), "ui74 frame: a deploy link without a project names none")
    check(link("deploycenter://search?q=is:failed") == .search("is:failed"), "ui74 frame: search link")
    check(link("deploycenter://select?project=vercel:shop-web") == .showName("vercel:shop-web", platform: nil)
          && link("deploycenter://select?key=k") == .show(key: "k") && link("deploycenter://") == .home && link("deploycenter://sessions") == .home,
          "ui74 frame: show a project, or only open the app")
    check(link("deploycenter://teleport") == .unsupported("teleport") && link("https://example.com") == nil, "ui74 frame: unknown links")

    var a = PhoneProject(provider: .vercel, id: "a", name: "shop-web"); a.domain = "shop-web.example.app"
    var b = PhoneProject(provider: .render, id: "b", name: "api-core"); b.domain = "https://api-core.example.app"
    check(AppLink.dropped("https://shop-web.example.app/cart", in: [a, b])?.id == "a" && AppLink.dropped("api-core.example.app", in: [a, b])?.id == "b"
          && AppLink.dropped("API-CORE", in: [a, b])?.id == "b" && AppLink.dropped("nothing", in: [a, b]) == nil && AppLink.dropped(" ", in: [a, b]) == nil,
          "ui74 frame: a dropped domain or name finds its project")

    var live = PhoneProject(provider: .vercel, id: "l", name: "live-one")
    live.deployable = true; live.liveState = "READY"; live.latestState = "READY"; live.liveSha = "x"; live.headSha = "x"; live.liveAt = Date(timeIntervalSince1970: 1)
    var pinned = PhoneProject(provider: .vercel, id: "p", name: "pinned-one")
    pinned.deployable = true; pinned.liveState = "READY"; pinned.latestState = "READY"; pinned.liveSha = "x"; pinned.headSha = "x"; pinned.liveAt = Date(timeIntervalSince1970: 1)
    check(FirstShown.pick([live, pinned], pins: [pinned.key])?.id == "p" && FirstShown.pick([live, pinned], pins: [])?.id == "l"
          && FirstShown.pick([], pins: []) == nil, "ui74 frame: a pinned project, else the first")

    check(UndoWords.text(["a"]) == L("a starts in a moment …", "a startet gleich …") && UndoWords.text(["a", "b", "c"]) == L("3 projects start in a moment …", "3 Projekte starten gleich …")
          && UndoWords.text([]).isEmpty, "ui74 frame: undo bar words")
    check(UndoWords.announcement(["a"], seconds: 5).contains("5"), "ui74 frame: undo announcement says the seconds")
}

func runUI74ToastChecks() {
    check(ToastTiming.seconds(characters: 10) == 5 && ToastTiming.seconds(characters: 60) == 8 && ToastTiming.seconds(characters: 1000) == 12,
          "ui74 toast: longer notes stay longer, at most 12 s")
    check(ToastTiming.seconds(characters: 10, slow: true) == 20 && ToastTiming.seconds(characters: 10, voiceOver: true) == 30
          && ToastTiming.seconds(characters: -5) == 5, "ui74 toast: Switch Control and VoiceOver get longer")
}

func runUI74AppChecks() {
    check(AppPage.forNote(AppPage.keyNote) == AppPage.keys && AppPage.forNote("evening-summary") == AppPage.insights
          && AppPage.forNote("morning-summary") == AppPage.insights && AppPage.forNote("grouped") == AppPage.history, "ui74 app: a note without a project leads somewhere")
    check(AppPage.forNote("approval:acme/shop#4") == AppPage.approvals && AppPage.forNote("claudewait:2026-12-1") == AppPage.sessions
          && AppPage.forNote("budget:2026-12:100") == AppPage.history, "ui74 app: an approval and a waiting session lead to their lists")
    check(NotePlan.project("feed") == nil && NotePlan.project("site") == "site" && NotePlan.project(nil) == nil
          && NoteChoice.wanted(id: "approval:a", key: "feed", failuresOnly: false, muted: ["feed", "site"])
          && !NoteChoice.wanted(id: "waiting:site", key: "site", failuresOnly: false, muted: ["feed", "site"]),
          "ui74 app: a note about no project is never muted or opened as one")
    check(QuickWords.counts(waiting: 3, failed: 1) == L("3 waiting · 1 failed", "3 warten · 1 Fehler") && QuickWords.counts(waiting: 0, failed: 0) == nil
          && QuickWords.counts(waiting: 0, failed: 2) == L("2 failed", "2 Fehler"), "ui74 app: quick action counts without names")
    check(QuickWords.refused(by: ["Vercel"]).hasPrefix("Vercel") && QuickWords.refused(by: []).contains(L("A key", "Ein Schlüssel"))
          && QuickWords.refused(by: ["Vercel", "Render"]).contains("Render"), "ui74 app: the refused note names the host")
    var box = NoteInbox()
    box.add(noteId: "failed:vercel:a-1", text: "a", project: "vercel:a", at: Date(timeIntervalSince1970: 100))
    box.add(noteId: nil, text: "b", project: "vercel:b", at: Date(timeIntervalSince1970: 200))
    box.add(noteId: "x", text: "c", project: nil, at: Date(timeIntervalSince1970: 300))
    box.markRead(noteIdentifier: "failed:vercel:a-1", project: "vercel:a")
    box.markRead(noteIdentifier: "deploy-vercel:b", project: "vercel:b")
    check(box.unread == 1 && box.entries.first(where: { $0.text == "c" })?.read == false, "ui74 app: a tapped note is read in the history")
}
