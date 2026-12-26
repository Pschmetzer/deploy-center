// App tests: rows. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_rows() {
    // What has changes: the script's word first, commits as a fallback.
    expect("script says changed", item(changed: true, last: "a", head: "a").hasNewCommits, true)
    expect("script says not changed", item(changed: false).hasNewCommits, false)
    expect("no word: different commits", item().hasNewCommits, true)
    expect("no word: same commit", item(head: "a").hasNewCommits, false)

    // What the row says.
    do {
        var i = item(changed: true)
        i.paused = true; i.staged = "dpl_1"
        let said = Row.stateTexts(i, unread: true, slower: 40, mainRedSince: "0123456789", waitWhy: "window closed").joined(separator: "|")
        expect("spoken states", said, [L("new commits", "neue Commits"), L("build 40 % longer", "Build 40 % länger"),
               L("main is red since 0123456", "main ist rot seit 0123456"), L("Paused", "Pausiert"),
               L("Build not promoted", "Build nicht live geschaltet"), "window closed"].joined(separator: "|"))
        i.stagedChecks = "failed"
        expect("staged: a failed check is named", i.stagedTitle, L("Check failed, not live", "Check fehlgeschlagen, nicht live"))
        expect("staged: the question warns", i.promoteQuestion.contains("Deployment Checks"), true)
        i.stagedChecks = nil
        expect("staged: no warning without checks", i.promoteQuestion.contains("Deployment Checks"), false)
        expect("spoken states: nothing", Row.stateTexts(item(changed: false), unread: false, slower: nil, mainRedSince: nil, waitWhy: "x").count, 0)
    }
    do {
        let q = SearchQuery("is:waiting host:render repo:shop api")
        expect("search: waiting", q.waiting ? "y" : "n", "y")
        expect("search: host", q.platform ?? "", "render")
        expect("search: repo", q.repo ?? "", "shop")
        expect("search: text", q.text, "api")
    }
    expect("selection cost none", Store.selectionCost(perBuild: [nil, nil]), "")
    expect("selection cost partial", Store.selectionCost(perBuild: [0.5, nil]).hasSuffix("+") ? "y" : "n", "y")
    expect("selection cost all", Store.selectionCost(perBuild: [0.5, 0.25]).hasSuffix("+") ? "y" : "n", "n")
    expect("head note empty without changes", DeployConfirm.headNote([item(changed: false)]), "")
    expect("careful: few, unmarked", DeployConfirm.careful([item(changed: true)], marks: ""), false)
    expect("careful: more than three", DeployConfirm.careful(Array(repeating: item(changed: true), count: 4), marks: ""), true)
    expect("careful: marked", DeployConfirm.careful([item(changed: true)], marks: "shop: critical"), true)
    do {
        var raw = SavedSearches.adding("is:failed", to: "")
        raw = SavedSearches.adding("host:render", to: raw)
        raw = SavedSearches.adding("is:failed", to: raw)
        expect("saved searches: newest first, no duplicate", SavedSearches.parse(raw).joined(separator: "|"), "is:failed|host:render")
        expect("saved searches: remove", SavedSearches.parse(SavedSearches.removing("is:failed", from: raw)).joined(separator: "|"), "host:render")
        var many = ""
        for n in 0..<20 { many = SavedSearches.adding("q\(n)", to: many) }
        expect("saved searches: limit", String(SavedSearches.parse(many).count), String(SavedSearches.limit))
    }
    expect("waiting list empty", DeployConfirm.waitingList([item(changed: false)]), "")
    expect("waiting list line", DeployConfirm.waitingList([item(changed: true, commits: 2, prs: 0)]).hasPrefix("- ") ? "y" : "n", "y")
    do {
        var a = item(changed: true, commits: 1, prs: 0)
        a.lastAt = Date().addingTimeInterval(-60)
        expect("freshness: just deployed", DeployConfirm.freshnessNote([a]).contains("5") ? "y" : "n", "y")
        var b = item(changed: true, commits: 1, prs: 0)
        b.headAt = Date().addingTimeInterval(-40 * 86400)
        expect("freshness: old commit", DeployConfirm.freshnessNote([b]).contains("30") ? "y" : "n", "y")
        expect("freshness: nothing", DeployConfirm.freshnessNote([item(changed: false)]), "")
    }
    expect("toggle failed on", SearchQuery.toggledFailed("api"), "api is:failed")
    expect("toggle failed off", SearchQuery.toggledFailed("api is:failed"), "api")
    expect("commits and PRs", Row.waitingText(item(changed: true, commits: 5, prs: 3)), L("5 commits · 3 PRs waiting", "5 Commits · 3 PRs warten"))
    expect("one of each", Row.waitingText(item(changed: true, commits: 1, prs: 1)), L("1 PR waiting", "1 PR wartet"))
    expect("commits only", Row.waitingText(item(changed: true, commits: 2, prs: 0)), L("2 commits waiting", "2 Commits warten"))
    expect("past 250 commits it is a floor", Row.waitingText(item(changed: true, commits: 300, prs: 40, partial: true)),
           L("300 commits, at least 40 PRs waiting", "300 Commits, mindestens 40 PRs warten"))
    expect("rewritten branch", Row.waitingText(item(changed: true, rewritten: true)),
           L("New changes (branch was rewritten)", "Neue Änderungen (Branch wurde umgeschrieben)"))

    // Deploy states in words, not raw API values.
    expect("state build_failed", Row.stateText("build_failed"), L("build failed", "Build fehlgeschlagen"))
    expect("state ERROR", Row.stateText("ERROR"), L("failed", "fehlgeschlagen"))
    expect("state trigger failed", Row.stateText("trigger failed (HTTP 500)"), L("trigger failed", "Auslösen fehlgeschlagen") + " (HTTP 500)")
    expect("name check: case and spaces aside", "\(NameCheck.matches(" Shop-API ", "shop-api")) \(NameCheck.matches("", "")) \(NameCheck.matches("shop", "shop-api"))", "true false false")
    do {
        let d = try! JSONDecoder().decode(Doctor.self, from: Data(#"{"jq":true,"githubCli":true,"githubLoggedIn":false,"renderKey":false,"perl":true,"curl":true}"#.utf8))
        let c = Health.checks(d, budget: Store.Budget(remaining: 50, limit: 5000, reset: 600), on: ["render"], now: Date(timeIntervalSince1970: 0))
        expect("health: what is wrong", c.filter { !$0.ok }.map(\.id), ["ghlogin", "ghbudget", "renderkey"])
        expect("health: vercel only when on", c.contains { $0.group == "Vercel" }, false)
        expect("health: no doctor", Health.checks(nil, budget: nil, on: []).map(\.id), ["script"])
        expect("health extras: nothing asked, no line", Health.extraChecks(HealthFacts()).map(\.id), [])
        var facts = HealthFacts()
        facts.aiKey = true; facts.aiKeyError = "refused"; facts.routineNeeded = true; facts.guardEnabled = true; facts.guardOverdueHours = 5
        facts.mcp = ["Claude Code": false, "Claude Desktop": true]; facts.freeBytes = 1_000_000
        let extra = Health.extraChecks(facts)
        expect("health extras: every point", extra.map(\.id), ["aikey", "autofixtoken", "guard", "mcp-Claude Code", "mcp-Claude Desktop", "disk"])
        expect("health extras: what is wrong", extra.filter { !$0.ok }.map(\.id), ["aikey", "autofixtoken", "guard", "mcp-Claude Desktop", "disk"])
        expect("health extras: every problem has a fix", extra.allSatisfy { $0.ok == ($0.fix == nil) }, true)
        facts = HealthFacts(); facts.routineNeeded = true; facts.routineToken = true; facts.routineTokenDays = TokenAge.limitDays
        facts.guardEnabled = false; facts.freeBytes = HealthFacts.lowDisk
        expect("health extras: an old token is a problem, a guard that is off is not",
               Health.extraChecks(facts).filter { !$0.ok }.map(\.id), ["autofixtoken"])
    }
    expect("first start: once, with something to turn off", "\(FirstStart.due(done: false, autoOn: 2)) \(FirstStart.due(done: true, autoOn: 2)) \(FirstStart.due(done: false, autoOn: 0))", "true false false")
    do {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        func je(_ m: Double, _ n: String, _ r: String, _ s: Double? = nil) -> JournalEntry { JournalEntry(at: t0.addingTimeInterval(m * 60), platform: "vercel", name: n, result: r, seconds: s, detail: nil) }
        let l = [je(0, "a", "live"), je(10, "a", "failed"), je(40, "a", "live"), je(50, "b", "preview"), je(60, "b", "rollback"), je(70, "b", "forced")]
        expect("stats: clean share", JournalStats.cleanShare(l).map { Int(($0 * 100).rounded()) } ?? -1, 60)
        let d = JournalStats.dora(l, days: 7)
        expect("stats: dora", "\(d.perWeek) \(Int((d.failRate ?? 0) * 100)) \(Int(d.restoreMedian ?? 0))", "3.0 40 1200")
        let fr = [je(0, "z", "live"), je(10, "z", "failed"), je(20, "z", "rollback"), je(30, "z", "live")]
        let df = JournalStats.dora(fr, days: 7)
        expect("stats: failed then rollback is one failure, recovered by the rollback", "\(Int((df.failRate ?? 0) * 100)) \(Int(df.restoreMedian ?? 0))", "25 600")
        let open = [je(0, "a", "failed"), je(10, "b", "live")]
        let none = JournalStats.dora(open, days: 0)
        expect("stats: dora without days, and a failure still open has no restore time", "\(none.perWeek) \(none.restoreMedian == nil)", "0.0 true")
        expect("day note: who failed", JournalFoot.failedNames(l), L("; failed: a", "; fehlgeschlagen: a"))
        expect("day note: nobody failed", JournalFoot.failedNames([je(0, "a", "live")]), "")
        expect("entry foot: the duration", JournalFoot.ids(je(0, "a", "live", 125)), "\n\n- " + L("Duration", "Dauer") + ": 2:05")
        expect("journal: duration","\(Journal.duration(125)) \(Journal.duration(7500))", "2:05 2 h 05")
        expect("journal: search by sha", Journal.filter([JournalEntry(platform: "Vercel", name: "x", result: "live", seconds: nil, detail: nil, sha: "a1b2c3d4", deployId: "dpl_9")], text: "a1b2c3", kind: nil).count, 1)
        expect("stats: costly failures", JournalStats.costlyFailures(l, perBuild: { $0 == "a" ? 0.5 : nil }).map { "\($0.name) \($0.failed) \($0.usd)" }, ["a 1 0.5"])
        let tr = (0..<10).map { je(Double($0), "c", "live", $0 < 5 ? 60 : 120) }
        expect("stats: slower builds", JournalStats.trends(tr).map { "\($0.before) \($0.recent)" }, ["60.0 120.0"])
        expect("stats: markdown escapes a bar", JournalStats.markdown([JournalEntry(at: t0, platform: "vercel", name: "x|y", result: "live", seconds: nil, detail: nil)]).contains("x\\|y"), true)
        let pr = JournalStats.periods(l, days: 1, now: t0.addingTimeInterval(86400))
        expect("stats: periods", "\(pr.recent.count) \(pr.before.count)", "6 0")
    }
    do {
        var n = JournalEntry(platform: "vercel", name: "a", result: "live", seconds: nil, detail: nil); n.note = "release mail"
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        expect("journal note round trip", (try? dec.decode(JournalEntry.self, from: enc.encode(n)))?.note ?? "", "release mail")
        expect("journal without note decodes", (try? dec.decode(JournalEntry.self, from: Data(#"{"at":"2026-01-01T00:00:00Z","platform":"vercel","name":"a","result":"live"}"#.utf8)))?.name ?? "", "a")
        let bare = JournalEntry(platform: "vercel", name: "x", result: "live", seconds: nil, detail: nil)
        expect("note: laid over its entry", Journal.noted([bare], [bare.id: "hi"]).map { $0.note ?? "-" }, ["hi"])
        expect("note: an empty one takes an older comment away", Journal.noted([n], [n.id: ""]).map { $0.note ?? "-" }, ["-"])
        expect("note: a comment in the line stays without one beside it", Journal.noted([n], [:]).map { $0.note ?? "-" }, ["release mail"])
        expect("search finds a note", Journal.filter([n], text: "mail", kind: nil).count, 1)
        expect("summary line", JournalStats.summaryLine([n]) ?? "", L("1 deploy, 0 failed", "1 Deploy, 0 fehlgeschlagen"))
    }
    expect("spoken summary", Speech.summary(waiting: 3, failed: 0, running: 1), L("3 projects wait, 1 running.", "3 Projekte warten, 1 läuft."))
    expect("spoken summary, nothing", Speech.summary(waiting: 0, failed: 0, running: 0), L("Nothing waits, nothing failed.", "Nichts wartet, nichts ist fehlgeschlagen."))
    expect("rollback note: reason and target", Store.rollbackNote("Hotfix", to: "dpl_1"), "Hotfix · " + L("back to dpl_1", "zurück auf dpl_1"))
    expect("rollback note: target alone", Store.rollbackNote(nil, to: "dpl_1"), L("back to dpl_1", "zurück auf dpl_1"))
    do {
        let a = Item(id: "prj_a", name: "a", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
        let b = Item(id: "prj_b", name: "b", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
        let seeded = Store.seeds([a, b], have: [Store.key(b)], medians: ["vercel/a": 90, "vercel/b": 30])
        expect("durations from the history: only rows without their own", seeded == [Store.key(a): [90]], true)
    }
    expect("trigger id: one line", Trigger(kind: "hook", where: "a", detail: "x\ny").id, "hookax y")
    expect("state unknown word",Row.stateText("some_new_state"), "some new state")

    // Demo mode: names in free text become their stand-ins, in one pass.
    UserDefaults.standard.set(true, forKey: "demoMode")
    var shop = item(); shop = Item(id: "shop-api", name: "shop-api", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    shop.repo = "acme/shop"
    expect("demo scrub", Demo.scrub("shop-api failed (acme/shop)", items: [shop]), "\(Demo.mask("shop-api")) failed (\(Demo.mask("acme/shop")))")
    UserDefaults.standard.removeObject(forKey: "demoMode")
    expect("no demo, no change", Demo.scrub("shop-api failed", items: [shop]), "shop-api failed")

    // Links.
    expect("compare link", item(changed: true).compareURL?.absoluteString ?? "nil", "https://github.com/me/app/compare/a...main")
    expect("no compare link without changes", item(changed: false).compareURL?.absoluteString ?? "nil", "nil")
    expect("Render dashboard, web", item(.render).dashboardURL?.absoluteString ?? "nil", "https://dashboard.render.com/web/srv-1")
    expect("Render dashboard, cron", item(.render, kind: "cron_job").dashboardURL?.absoluteString ?? "nil", "https://dashboard.render.com/cron/srv-1")
    expect("Vercel has none", item().dashboardURL?.absoluteString ?? "nil", "nil")

    // A price per build only when every build was counted.
    let costs = try! JSONDecoder().decode(Costs.self, from: Data("""
    {"days":[],"projects":[{"name":"app","build":10,"builds":4}],"offDay":null,"buildsComplete":true}
    """.utf8))
    expect("per build", costs.perBuild("app") ?? -1, 2.5)
    let partial = try! JSONDecoder().decode(Costs.self, from: Data("""
    {"days":[],"projects":[{"name":"app","build":10,"builds":4}],"offDay":null,"buildsComplete":false}
    """.utf8))
    expect("no price from a short count", partial.perBuild("app") == nil, true)

    // A change that deletes data has its own word and symbol, alone and next to a migration.
    func risk(_ kinds: String...) -> Risk {
        Risk(level: "red", reasons: kinds.map { Risk.Reason(kind: $0, level: "red", files: nil, text: "x") }, files: nil, lines: nil)
    }
    let gone = L("Deletes data", "Löscht Daten"), risky = L("risky to ship", "riskant zum Ausliefern")
    for r in [risk("destructive"), risk("migrations", "destructive")] {
        expect("destructive: word", Row.riskWord(r), gone)
        expect("destructive: symbol", Row.riskSymbol(r), "trash.fill")
        expect("destructive: spoken", Row.riskSpoken(r), risky + ": " + gone)
    }
    expect("migration alone: word", Row.riskWord(risk("migrations")), L("migration", "Migration"))
    expect("migration alone: symbol", Row.riskSymbol(risk("migrations")), "exclamationmark.triangle.fill")
    expect("migration alone: spoken", Row.riskSpoken(risk("migrations")), risky)
    expect("other kinds: word", ["env", "runtime", "size", "lockfile", "config", "new"].map { Row.riskWord(risk($0)) },
           [L("env files", "Env-Dateien"), L("runtime", "Laufzeit"), L("large diff", "großer Diff"),
            L("dependencies", "Abhängigkeiten"), L("config", "Konfiguration"), L("risky", "riskant")])
}
