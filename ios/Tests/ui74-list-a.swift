// Checks for the list points 12–236 of docs/IDEEN-74-ios-ui.md, part A (first half). Called once from main.swift.

import Foundation

func runUI74ListPartAChecks() {
    let ud = UserDefaults(suiteName: "ios-tests-ui74-list-a-\(UUID().uuidString)")!
    runUI74ListPartA1(ud)
    runUI74ListPartA2()
    runUI74ListPartA3()
    runUI74ListPartA4()
}

/// IDEEN-74 ui part A, 12–105: the first deploys named apart, pin order, the next snooze end, same changes as shown.
private func runUI74ListPartA1(_ ud: UserDefaults) {
    check(DeployAllLabel.neverLine([]) == nil, "ui74 a1: no first deploys, no line")
    check(DeployAllLabel.neverLine(["shop-web"]) == L("First deploy ever: shop-web.", "Erster Deploy überhaupt: shop-web."), "ui74 a1: one first deploy")
    check(DeployAllLabel.neverLine(["a", "b"])?.contains("2") == true, "ui74 a1: first deploys counted")
    check(DeployAllLabel.one("api-core") == L("Deploy api-core …", "api-core deployen …"), "ui74 a1: one waiting project")
    let now = Date(timeIntervalSince1970: 1_000_000)
    check(Snooze.nextEnd([:], now: now) == nil, "ui74 a1: nothing hidden, no wake-up")
    check(Snooze.nextEnd(["a": now.addingTimeInterval(60), "b": now.addingTimeInterval(30), "c": now.addingTimeInterval(-5)], now: now) == now.addingTimeInterval(30),
          "ui74 a1: the next end is the earliest still ahead")
    ud.set(["a", "x", "b", "c"], forKey: Pins.defaultsKey)
    // x is pinned but hidden by the filter: moving c to the top of what is shown leaves x where it was.
    Pins.move(shown: ["a", "b", "c"], from: IndexSet(integer: 2), to: 0, ud)
    check(Pins.ordered(ud) == ["c", "x", "a", "b"], "ui74 a1: a move among the shown pins keeps the hidden one in place")
    Pins.move(shown: ["c", "a", "b"], from: IndexSet(integer: 0), to: 3, ud)
    check(Pins.ordered(ud) == ["a", "x", "b", "c"], "ui74 a1: a move to the end")
    func p(_ id: String) -> PhoneProject { PhoneProject(provider: .vercel, id: id, name: id) }
    ud.set(["a", "x", "b", "c"].map { p($0).key }, forKey: Pins.defaultsKey)
    check(Pins.inOrder([p("b"), p("a"), p("z")], ud).map(\.id) == ["a", "b"], "ui74 a1: pinned rows in pin order")
    ud.removeObject(forKey: Pins.defaultsKey)
    check(AutoHint.shows(count: 2, dismissed: -1) && !AutoHint.shows(count: 2, dismissed: 2) && AutoHint.shows(count: 3, dismissed: 2)
          && !AutoHint.shows(count: 0, dismissed: -1), "ui74 a1: the auto-deploy hint comes back when the number changes")
    check(LongGroup.cut(16, open: false, searching: false) == 10 && LongGroup.cut(15, open: false, searching: false) == nil
          && LongGroup.cut(30, open: true, searching: false) == nil && LongGroup.cut(30, open: false, searching: true) == nil, "ui74 a1: long groups cut")
    func waiting(_ id: String, repo: String, titles: [String]) -> PhoneProject {
        var x = p(id); x.repo = repo; x.branch = "main"; x.deployable = true; x.liveSha = "a"; x.headSha = "b"; x.pendingCommits = titles.count
        x.pendingTitles = titles; x.liveState = "READY"; x.latestState = "READY"; return x
    }
    let one = waiting("one", repo: "acme/mono", titles: ["fix"]), two = waiting("two", repo: "acme/mono", titles: ["fix"])
    let other = waiting("other", repo: "acme/else", titles: ["fix"])
    // Shown as two -> one in a section: the hint goes on "one" and names "two".
    let same = SameChanges.firstOf(sections: [[two, other], [one]])
    check(same.isEmpty, "ui74 a1: same changes only inside one section")
    let same2 = SameChanges.firstOf(sections: [[two, other, one]])
    check(same2 == [one.key: two.key], "ui74 a1: same changes follow the shown order and name the first")
}

private enum Group74 { static var attentionTitle: String { PhoneProject.Group.attention.title } }

/// IDEEN-74 ui part A, 124–168: stand-ins, the iPad's first pick, window title, placeholders, the empty state.
func runUI74ListPartA2() {
    let alias = NameMask.alias("acme/mono")
    check(NameMask.repoAlias("acme/mono") == L("Repository ", "Repository ") + String(alias.suffix(3)), "ui74 a2: repository stand-in keeps the code")
    func p(_ id: String, failed: Bool = false, waiting: Bool = false) -> PhoneProject {
        var x = PhoneProject(provider: .vercel, id: id, name: id)
        x.repo = "x/y"; x.branch = "main"; x.deployable = true; x.liveSha = "a"; x.headSha = waiting ? "b" : "a"
        x.pendingCommits = waiting ? 1 : nil; x.liveState = "READY"; x.latestState = failed ? "ERROR" : "READY"
        return x
    }
    let calm = p("calm"), wait = p("wait", waiting: true), bad = p("bad", failed: true)
    check(ListPick.first([calm, wait, bad]) == bad.key, "ui74 a2: the iPad opens the failed one first")
    check(ListPick.first([calm, wait]) == wait.key && ListPick.first([calm]) == nil, "ui74 a2: else the first waiting, else none")
    check(ListPick.windowTitle(waiting: 3, failed: 0) == L("Deploy Center – 3 waiting", "Deploy Center – 3 warten")
          && ListPick.windowTitle(waiting: 0, failed: 0) == "Deploy Center" && ListPick.windowTitle(waiting: 2, failed: 1).contains("1"), "ui74 a2: window title")
    check(ListPick.shortSha("0123456789abcdef") == "0123456" && ListPick.shortSha("abc") == "abc", "ui74 a2: short SHA")
    check(ListPick.placeholderRows(height: 640, density: .comfortable) == 10 && ListPick.placeholderRows(height: 100, density: .compact) == 3
          && ListPick.placeholderRows(height: 5000, density: .compact) == 20, "ui74 a2: placeholder rows fill the height")
    check(EmptyHint.keyProblem(["Vercel: HTTP 401 Unauthorized"], refused: false) && EmptyHint.keyProblem([], refused: true)
          && !EmptyHint.keyProblem(["Render: HTTP 500"], refused: false) && !EmptyHint.keyProblem(["4010 items"], refused: false), "ui74 a2: key problems")
    check(EmptyHint.checked(vercel: true, team: "acme-labs", render: true, masked: false) == L("Checked: Vercel (team acme-labs), Render", "Geprüft: Vercel (Team acme-labs), Render")
          && EmptyHint.checked(vercel: false, team: nil, render: false, masked: false) == nil
          && EmptyHint.checked(vercel: true, team: "acme-labs", render: false, masked: true)?.contains("acme") == false, "ui74 a2: checked accounts")
}

/// IDEEN-74 ui part A, 170–205: counts without hidden ones, the good line, spoken zeros, numbers.
func runUI74ListPartA3() {
    func p(_ id: String, failed: Bool = false, waiting: Bool = false, prs: Int? = nil) -> PhoneProject {
        var x = PhoneProject(provider: .vercel, id: id, name: id)
        x.repo = "x/" + id; x.branch = "main"; x.deployable = true; x.liveSha = "a"; x.headSha = waiting ? "b" : "a"
        x.pendingCommits = waiting ? 1 : nil; x.pendingPRs = prs; x.liveState = "READY"; x.latestState = failed ? "ERROR" : "READY"
        return x
    }
    let all = [p("calm"), p("w1", waiting: true, prs: 2), p("w2", waiting: true), p("bad", failed: true)]
    let c = SummaryCounts(all)
    check(c.waiting == 2 && c.prs == 2 && c.failed == 1 && c.total == 4 && c.allGood == nil, "ui74 a3: counts")
    let h = SummaryCounts(all, hidden: [all[1].key, all[3].key])
    check(h.waiting == 1 && h.prs == 0 && h.failed == 0, "ui74 a3: hidden projects are not counted")
    check(SummaryCounts([p("a"), p("b")]).allGood == L("All 2 projects up to date", "Alle 2 Projekte aktuell")
          && SummaryCounts([p("a")]).allGood == L("Your project is up to date", "Dein Projekt ist aktuell") && SummaryCounts([]).allGood == nil, "ui74 a3: one good line")
    check(SummaryWords.said(0, .building) == L("none building", "keins baut") && SummaryWords.said(0, .failed) == L("no failures", "keine Fehler")
          && SummaryWords.said(3, .waiting) == L("3 projects waiting", "3 Projekte warten") && SummaryWords.said(1, .prs) == L("1 PR waiting", "1 PR wartet"), "ui74 a3: spoken numbers")
    check(StatNumber.text(5) == "5" && StatNumber.text(12_345).count < "12345".count + 2 && StatNumber.text(12_345) != "12345", "ui74 a3: big numbers are formatted")
}

/// IDEEN-74 ui part A, 212–236: the deploy question's words, the first line of a message, the cause, the running time.
func runUI74ListPartA4() {
    check(RowWords.hint(opens: false, deploy: true, rollBack: true).isEmpty, "row hint: none for a row that does not open")
    let plain = RowWords.hint(opens: true, deploy: false, rollBack: false), both = RowWords.hint(opens: true, deploy: true, rollBack: true)
    check(!plain.isEmpty && both.hasPrefix(plain) && both != plain, "row hint: names the actions")
    check(RowWords.hint(opens: true, deploy: true, rollBack: false) != both, "row hint: only what the row can do")
    check(RowWords.firstLine("Fix the header\n\nLong body") == "Fix the header", "ui74 a4: first line only")
    let long = String(repeating: "x", count: 100)
    check(RowWords.firstLine(long).count == 80 && RowWords.firstLine(long).hasSuffix("…"), "ui74 a4: cut at 80 with an ellipsis")
    check(RowWords.elapsed(83) == "1:23" && RowWords.elapsed(3723) == "1:02:03" && RowWords.elapsed(-5) == "0:00", "ui74 a4: elapsed time")
    var p = PhoneProject(provider: .render, id: "api-core", name: "api-core")
    p.repo = "x/api"; p.branch = "main"; p.deployable = true; p.liveSha = "a"; p.headSha = "b"; p.pendingCommits = 2
    p.headMsg = "Add the login\nwith a long body"; p.liveState = "live"; p.latestState = "build_failed"; p.latestAt = Date(timeIntervalSinceNow: -3 * 86400)
    // Tuesday 10:00, no note: no warning lines.
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let tuesday = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10))!
    let ud = UserDefaults(suiteName: "ios-tests-ui74-a4-\(UUID().uuidString)")!
    let s = p.deploySummary(now: tuesday, ud)
    check(s.contains(L("pipeline minutes", "Pipeline-Minuten")) && !s.contains(L("build minutes", "Build-Minuten")), "ui74 a4: Render says pipeline minutes")
    check(s.contains(L("(failed)", "(fehlgeschlagen)")), "ui74 a4: the last deploy failed, said")
    check(!s.contains("long body") && s.contains("Add the login"), "ui74 a4: only the first line of the message")
    ProjectNotes.set("not on Fridays", for: p.key, ud)
    let n = p.deploySummary(now: tuesday, ud)
    let lines = n.split(separator: "\n").map(String.init)
    let noteAt = lines.firstIndex { $0.hasPrefix(L("Your note: ", "Deine Notiz: ")) }, goesAt = lines.firstIndex { $0.contains("api-core") || $0.contains("Render") }
    check(noteAt != nil && goesAt != nil && noteAt! < goesAt!, "ui74 a4: warnings and the note come first")
    var v = PhoneProject(provider: .vercel, id: "shop-web", name: "shop-web")
    v.repo = "x/shop"; v.branch = "main"; v.deployable = true; v.liveSha = "a"; v.headSha = "b"; v.pendingCommits = 1; v.liveState = "READY"; v.latestState = "READY"
    check(v.deploySummary(now: tuesday, ud).contains(L("build minutes", "Build-Minuten")), "ui74 a4: Vercel says build minutes")
    check(PhoneProject(provider: .vercel, id: "z", name: "z").stateText.isEmpty == false, "ui74 a4: the state words are here for the tests")
    // The cause comes from the failure log saved on this iPhone.
    let logURL = LogCache.url
    LogCache.url = FileManager.default.temporaryDirectory.appendingPathComponent("dc-ui74-a4-\(UUID().uuidString).json")
    check(RowWords.cause(p) == nil, "ui74 a4: no saved log, no cause")
    LogCache.save(BuildLog(lines: ["npm ERR! Cannot find module 'left-pad'"], errorAt: 0), project: p.key, deploy: p.latestId ?? "")
    let cause = RowWords.cause(p, german: false)
    check(cause.map { $0.count <= 48 && !$0.isEmpty } == true, "ui74 a4: the saved log gives a short cause")
    LogCache.clear(); LogCache.url = logURL
}
