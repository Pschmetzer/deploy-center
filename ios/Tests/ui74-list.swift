// Checks for the logic points of docs/IDEEN-74-ios-ui.md, part list. Called once from main.swift.

import Foundation

func runUI74ListChecks() {
    func proj(_ id: String, _ prov: ProviderKind = .vercel, repo: String? = nil, pending: Int? = nil, state: String? = "READY") -> PhoneProject {
        var p = PhoneProject(provider: prov, id: id, name: id)
        p.repo = repo; p.branch = "main"; p.deployable = true; p.pendingCommits = pending
        p.liveSha = "a"; p.headSha = pending == nil ? "a" : "b"; p.liveState = state; p.latestState = state
        return p
    }
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))! }
    let ud = UserDefaults(suiteName: "ios-tests-ui74-list-\(UUID().uuidString)")!

    // MARK: Search terms
    var auto = proj("auto", pending: 2); auto.autoDeploy = true; auto.pendingPRs = 1
    var paused = proj("paused", .render); paused.paused = true
    var never = PhoneProject(provider: .vercel, id: "never", name: "never"); never.repo = "x/n"; never.branch = "main"; never.deployable = true; never.headSha = "h"; never.headAt = at(2026, 12, 1, 9)
    let calm = proj("calm")
    var unknown = proj("unk"); unknown.fetchError = "x"
    func finds(_ q: String, _ p: PhoneProject) -> Bool { ListSearch(q).matches(p, pinned: false, masked: false) }
    check(finds("is:auto", auto) && !finds("is:auto", calm), "ui74 list: is:auto")
    check(finds("is:paused", paused) && !finds("is:paused", calm), "ui74 list: is:paused")
    check(never.neverDeployed && finds("is:never", never) && !finds("is:never", calm), "ui74 list: is:never")
    check(finds("is:pr", auto) && !finds("is:pr", calm), "ui74 list: is:pr")
    check(unknown.unknown && finds("is:unknown", unknown) && !finds("is:unknown", calm), "ui74 list: is:unknown")
    let neg = ListSearch("-is:failed -platform:render -repo:x/old shop")
    check(neg.notStates == ["failed"] && neg.notPlatforms == ["render"] && neg.notRepos == ["x/old"] && neg.words == ["shop"], "ui74 list: negated terms parsed")
    check(!finds("-platform:render", paused) && finds("-platform:render", calm) && !finds("-is:auto", auto) && finds("-is:auto", calm), "ui74 list: negation excludes")
    check(!finds("-repo:x/n", never) && finds("-repo:x/n", calm), "ui74 list: -repo excludes")
    check(ListSearch("-is:failed").isEmpty == false && ListSearch("-foo").words == ["-foo"], "ui74 list: a minus word stays a word")
    let typo = ListSearch("is:faild platform:x")
    check(typo.unknownTerms == ["is:faild", "platform:x"] && typo.words == ["is:faild", "platform:x"], "ui74 list: unknown terms collected")
    check(QueryDescription.hint(typo, masked: false) == L("Unknown filter: is:faild", "Unbekannter Filter: is:faild"), "ui74 list: unknown filter hint")
    let de = ListSearch("ist:fehler ist:wartet IST:baut ist:aktuell ist:angeheftet plattform:render")
    check(de.states == ["failed", "waiting", "building", "live", "pinned"] && de.platforms == ["render"] && de.words.isEmpty, "ui74 list: German synonyms")
    let quoted = ListSearch("\"shop web\" is:failed “api core”")
    check(quoted.words == ["shop web", "api core"] && quoted.states == ["failed"], "ui74 list: quoted groups")
    let sw = proj("shop web")
    check(finds("\"shop web\"", sw) && !finds("\"shop web\"", proj("web shop")), "ui74 list: quoted group matches as a whole")
    check(ListSearch("repo:").isEmpty && ListSearch("shop repo:").words == ["shop"] && ListSearch("is:").isEmpty, "ui74 list: empty repo: is ignored while typing")
    let pasted = ListSearch("is:failed\u{00A0}platform:render\nshop")
    check(pasted.states == ["failed"] && pasted.platforms == ["render"] && pasted.words == ["shop"], "ui74 list: non-breaking space and line break separate")
    // Risk kinds instead of text
    check(DeployWarnings.riskKinds(["Add migration for orders"]) == [.migration] && finds("is:migration", { var p = proj("m"); p.pendingTitles = ["Add migration"]; return p }()), "ui74 list: migration as a kind")
    check(DeployWarnings.risks(["Read a new env var"]) == [DeployWarnings.Risk.env.text], "ui74 list: risk texts from kinds")
    // Item 170: is:approved and is:needs-approval read the approval status the list is given; not known matches neither.
    let aq = ListSearch("is:approved -ist:braucht-freigabe")
    check(aq.states == ["approved"] && aq.notStates == ["needs-approval"], "ui74 list 170: approval terms, German too")
    check(ListSearch("is:approved").matches(proj("a"), pinned: false, masked: false, approval: .approved)
          && !ListSearch("is:approved").matches(proj("a"), pinned: false, masked: false), "ui74 list 170: is:approved, unknown matches nothing")
    check(ListSearch("is:needs-approval").matches(proj("n"), pinned: false, masked: false, approval: .needed(have: 1, need: 2))
          && ListSearch("is:needs-approval").matches(proj("n"), pinned: false, masked: false, approval: .blocked)
          && !ListSearch("is:needs-approval").matches(proj("n"), pinned: false, masked: false, approval: .notNeeded), "ui74 list 170: is:needs-approval")
    check(ListSearch.suggestions(for: "is:ap") == ["is:approved"], "ui74 list 170: suggested")
    // Suggestions
    check(ListSearch.suggestions(for: "is:failed is:f") == [], "ui74 list: used terms not suggested")
    check(ListSearch.suggestions(for: "is:failed is:") .contains("is:failed") == false && ListSearch.suggestions(for: "is:").contains("is:failed"), "ui74 list: only the used one left out")
    let repoNames = ["acme/web", "acme/api", "Acme/web", "other/x"]
    check(ListSearch.suggestions(for: "repo:", repos: repoNames, masked: false) == ["repo:acme/api", "repo:acme/web", "repo:other/x"], "ui74 list: repo names suggested")
    check(ListSearch.suggestions(for: "repo:ap", repos: repoNames, masked: false) == ["repo:acme/api"], "ui74 list: repo names filtered")
    check(ListSearch.suggestions(for: "repo:", repos: repoNames, masked: true).isEmpty, "ui74 list: no repo names while hidden")
    check(ListSearch.stateWords.allSatisfy { ListSearch.explain("is:" + $0) != nil } && ListSearch.platformWords.allSatisfy { ListSearch.explain("platform:" + $0) != nil },
          "ui74 list: every term explained")
    check(ListSearch.explain("is:failed") == L("failed builds", "fehlgeschlagene Builds") && ListSearch.explain("is:stale") == L("waiting over 7 days", "wartet über 7 Tage")
          && ListSearch.explain("is:risky") == L("risky commit titles", "heikle Commit-Titel") && ListSearch.explain("shop") == nil, "ui74 list: explain texts")
    check(QueryDescription.spoken(ListSearch("is:failed -platform:render")) == L("failed builds, not Render services", "fehlgeschlagene Builds, nicht Render-Dienste"), "ui74 list: spoken description")
    check(QueryDescription.hint(ListSearch("repo:web"), masked: true) != nil && QueryDescription.hint(ListSearch("repo:web"), masked: false) == nil, "ui74 list: repo hint while hidden")

    // MARK: Headline
    var red = proj("red"); red.latestState = "ERROR"
    var busy = proj("busy"); busy.latestState = "BUILDING"
    check(ListHeadline.line([proj("w", pending: 2), red, busy]) == L("1 failed · 1 waiting · 1 building", "1 Fehler · 1 warten · 1 bauen"), "ui74 list: headline failures first")
    check(ListHeadline.line([calm, proj("calm2"), proj("calm3")]) == L("All 3 projects are up to date.", "Alle 3 Projekte sind aktuell.")
          && ListHeadline.line([calm]) == L("Your project is up to date.", "Dein Projekt ist aktuell."), "ui74 list: headline counts the calm ones")

    // MARK: Same changes
    func w(_ id: String, repo: String, titles: [String]) -> PhoneProject { var p = proj(id, repo: repo, pending: titles.count); p.pendingTitles = titles; return p }
    let same = [w("b", repo: "x/y", titles: ["one"]), w("a", repo: "x/y", titles: ["one"])]
    check(SameChanges.firstOf(same) == ["Vercel/a": "Vercel/b"], "ui74 list: same changes name the first")
    check(SameChanges.repeated(sections: [same], sort: .name) == ["Vercel/b"], "ui74 list: same changes in shown order")
    check(RowDensity.compact.subtitle == L("Name and state only", "Nur Name und Stand") && RowDensity.comfortable.subtitle != RowDensity.compact.subtitle, "ui74 list: density subtitle")

    // MARK: Sorting, since last visit
    check(ListSort.standard.title == L("As loaded", "Wie geladen") && ListSort.waiting.title == L("Most waiting commits", "Meiste wartende Commits"), "ui74 list: sort titles")
    let nilCount = proj("nil", pending: nil), zero = proj("zero", pending: 0), two = proj("two", pending: 2)
    check(ListSort.waiting.sorted([zero, nilCount, two]).map(\.id) == ["two", "nil", "zero"], "ui74 list: unknown count before zero")
    let t0 = at(2026, 12, 10, 12)
    var fresh = proj("fresh", pending: 3); fresh.headAt = t0.addingTimeInterval(60)
    var older = proj("older", pending: 1); older.headAt = t0.addingTimeInterval(-60)
    var failedNow = proj("f"); failedNow.latestState = "ERROR"; failedNow.latestAt = t0.addingTimeInterval(10)
    check(SinceVisit.newlyWaiting([fresh, older], since: t0) == 1, "ui74 list: newly waiting counted")
    check(SinceVisit.line([fresh, failedNow], since: t0) == L("Since your last visit: 1 failed, 1 new change waiting", "Seit deinem letzten Besuch: 1 fehlgeschlagen, 1 neue Änderung wartet"), "ui74 list: since visit line")
    var mine = proj("mine"); mine.liveAt = t0.addingTimeInterval(5)
    var theirs = proj("theirs"); theirs.liveAt = t0.addingTimeInterval(5)
    check(SinceVisit.line([mine, theirs], since: t0, own: ["Vercel/mine"]) == L("Since your last visit: 2 newly live (1 by you)", "Seit deinem letzten Besuch: 2 neu live (davon 1 von dir)")
          && SinceVisit.line([mine], since: t0, own: ["Vercel/mine"]) == L("Since your last visit: 1 newly live (by you)", "Seit deinem letzten Besuch: 1 neu live (von dir)"), "ui74 list: own deploys told apart")
    let wasOk = proj("f")
    check(ListNews.changes(old: [wasOk], new: [failedNow]).failed.map(\.id) == ["f"], "ui74 list: a new failure is news")
    check(ListNews.changes(old: [failedNow], new: [failedNow]).failed.isEmpty, "ui74 list: an old failure is no news")
    check(ListNews.changes(old: [], new: [failedNow]).failed.isEmpty, "ui74 list: a host read for the first time has no news")
    check(ListNews.changes(old: [failedNow], new: [wasOk]).fixed.map(\.id) == ["f"], "ui74 list: fixed")
    var named = proj("shop"); named.domain = "shop.example"
    check(ListSearch("is:domain").matches(named, pinned: false) && !ListSearch("is:domain").matches(wasOk, pinned: false), "ui74 list: is:domain")

    check(SummaryCounts.sinceFailure([0, 2, 0, 0]) == L("Last failure 2 days ago", "Letzter Fehler vor 2 Tagen") && SummaryCounts.sinceFailure(nil) == nil
          && SummaryCounts.sinceFailure([0, 0]) == L("No failed deploy in 2 days", "Seit 2 Tagen kein fehlgeschlagener Deploy"), "ui74 list: since the last failure")

    // MARK: Notes
    ProjectNotes.set("\n  not on Fridays \n\n", for: "k", now: t0, ud)
    check(ProjectNotes.get("k", ud) == "not on Fridays", "ui74 list: note saved trimmed")
    ProjectNotes.set(String(repeating: "x", count: 299) + " tail", for: "k", now: t0, ud)
    check(ProjectNotes.get("k", ud).count == 299 && ProjectNotes.limit == 300, "ui74 list: note trimmed after the cut")
    ProjectNotes.set(String(repeating: "y", count: 400), for: "k", now: t0, ud)
    check(ProjectNotes.get("k", ud).count == ProjectNotes.limit, "ui74 list: note keeps exactly the limit")
    check(ProjectNotes.editedAt("k", ud) == t0 && ProjectNotes.editedText("k", now: t0.addingTimeInterval(3 * 86400), calendar: cal, ud) == L("Edited 3 days ago", "Geändert vor 3 Tagen")
          && ProjectNotes.editedText("none", ud) == nil, "ui74 list: note edit date")
    ProjectNotes.set("other", for: "gone", now: t0, ud)
    ProjectNotes.prune(keeping: ["k"], ud)
    check(ProjectNotes.get("gone", ud).isEmpty && !ProjectNotes.get("k", ud).isEmpty && ProjectNotes.editedAt("gone", ud) == nil, "ui74 list: notes pruned")

    // MARK: Deploy warnings
    check(DeployWarnings.night(now: at(2026, 12, 16, 23), calendar: cal) == L("It is late at night.", "Es ist spät in der Nacht.")
          && DeployWarnings.night(now: at(2026, 12, 16, 5), calendar: cal) != nil && DeployWarnings.night(now: at(2026, 12, 16, 12), calendar: cal) == nil, "ui74 list: night warning")
    check(DeployWarnings.window(now: at(2026, 12, 25, 10), calendar: cal) == L("It is a public holiday.", "Es ist ein Feiertag.")
          && DeployWarnings.window(now: at(2027, 1, 1, 10), calendar: cal) != nil && DeployWarnings.window(now: at(2026, 12, 23, 10), calendar: cal) == nil, "ui74 list: holidays")
    check(DeployWarnings.riskKinds(["Bump lodash from 4.17.20 to 4.17.21"]) == [.deps], "ui74 list: Dependabot title")
    check(DeployWarnings.riskKinds(["Abhängigkeiten aktualisiert", "Umgebungsvariable ergänzt"]) == [.env, .deps], "ui74 list: German titles")
    check(DeployWarnings.joined(["a", "b", "c"]) == L("a, b and c", "a, b und c") && DeployWarnings.joined(["a"]) == "a", "ui74 list: risks joined with and")
    var big = proj("big", pending: 24); big.pendingTitles = ["Add migration for orders"]
    check(DeployWarnings.lines(big, now: at(2026, 12, 16, 12), ud).contains("⚠️ " + L("A migration goes live together with 23 other commits.", "Eine Migration geht zusammen mit 23 anderen Commits live.")), "ui74 list: migration in a big queue")
    ProjectNotes.set("watch", for: big.key, now: t0, ud)
    check(DeployWarnings.many([big], ud)?.hasPrefix(L("Look first", "Vorher ansehen")) == true, "ui74 list: look first wording")

    // MARK: Today card, build minutes
    var today = TodaySummary([calm], now: t0, calendar: cal)
    check(!today.text.contains(L("Projects waiting", "Wartende Projekte")) && today.text.contains(L("Failing now", "Derzeit fehlgeschlagen") + ": 0"), "ui74 list: zero rows left out, failed 0 stays")
    today.waiting = 2
    check(today.text.contains(L("Projects waiting", "Wartende Projekte") + ": 2") && today.rows[0].0 == L("Projects live today", "Heute live gegangene Projekte"), "ui74 list: today rows")
    let shared = today.text(asOf: t0, demo: true).components(separatedBy: "\n")
    check(shared.count >= 3 && shared[1].hasPrefix(L("As of ", "Stand ")) && shared[2] == L("(demo data)", "(Demodaten)"), "ui74 list: shared text with time and demo")
    check(!today.text.contains(L("(demo data)", "(Demodaten)")), "ui74 list: no demo line by default")
    check(BuildMinutes.text(seconds: 30) == L("< 1 min", "< 1 Min.") && BuildMinutes.text(seconds: 720) == L("12 min", "12 Min.")
          && BuildMinutes.text(seconds: 8100) == L("2 h 15 min", "2 Std. 15 Min.") && BuildMinutes.text(seconds: 7200) == L("2 h", "2 Std."), "ui74 list: build minutes")

    // MARK: Repository groups
    var rf = proj("rf", repo: "x/red"); rf.latestState = "ERROR"
    let groups = RepoGroups.groups([proj("b1", repo: "x/busy", pending: 4), rf])
    check(groups.map(\.repo) == ["x/red", "x/busy"], "ui74 list: groups with a failure first")
    check(RepoGroups.groups([rf, proj("r2", repo: "x/red", pending: 5)])[0].line == L("2 projects · 1 failed · 5 commits waiting", "2 Projekte · 1 fehlgeschlagen · 5 Commits warten"), "ui74 list: group line names failures")
    RepoGroups.toggle("x/gone", ud); RepoGroups.toggle("x/keep", ud)
    RepoGroups.prune(keeping: ["x/keep"], ud)
    check(RepoGroups.collapsed(ud) == ["x/keep"], "ui74 list: collapsed repos pruned")

    // MARK: Snooze
    let fri = at(2026, 12, 18, 20), tue = at(2026, 12, 15, 9)
    check(SnoozeLength.available(now: fri, calendar: cal).last == .monday && !SnoozeLength.available(now: tue, calendar: cal).contains(.monday)
          && !SnoozeLength.allCases.contains(.monday), "ui74 list: until Monday only Fri–Sun")
    check(SnoozeLength.monday.end(from: fri, calendar: cal) == at(2026, 12, 21, 0) && SnoozeLength.monday.title == L("Until Monday", "Bis Montag"), "ui74 list: until Monday ends Monday 0:00")
    let one = ["a": fri.addingTimeInterval(3600)]
    check(Snooze.summary(one, now: fri, calendar: cal)?.hasPrefix(L("1 hidden, back at ", "1 ausgeblendet, kommt um ")) == true, "ui74 list: snooze summary singular")
    let two2 = ["a": fri.addingTimeInterval(3600), "b": fri.addingTimeInterval(7200)]
    check(Snooze.summary(two2, only: ["b"], now: fri, calendar: cal)?.hasPrefix("1 ") == true && Snooze.summary(two2, only: [], now: fri, calendar: cal) == nil, "ui74 list: snooze summary counts only listed")
    let sameDay = Snooze.summary(one, now: fri, calendar: cal) ?? "", nextDay = Snooze.summary(["a": at(2026, 12, 21, 9)], now: fri, calendar: cal) ?? ""
    check(sameDay.count < nextDay.count, "ui74 list: snooze summary names the day when not today")
    Snooze.clear(ud)
    Snooze.hide("x", now: fri, ud)
    check(Snooze.active(now: fri, ud)["x"] == SnoozeLength.tomorrow.end(from: fri), "ui74 list: hide until tomorrow is SnoozeLength.tomorrow")
    Snooze.hide("y", for: .hour, now: fri, ud)
    Snooze.show("x", now: fri, ud)
    check(Snooze.active(now: fri, ud).keys.sorted() == ["y"], "ui74 list: one project shown again")
    Snooze.clear(ud)

    // MARK: Avatar
    check(Avatar.letter("Project K7Q", masked: true) == "K" && Avatar.letter("Projekt 9AB", masked: true) == "9" && Avatar.letter("Project K7Q", masked: false) == "P", "ui74 list: avatar letter from the stand-in code")
    check(Avatar.letter("ßtraße", masked: false) == "S" && Avatar.letter("ßtraße", masked: false).count == 1, "ui74 list: avatar one character")
    check(Avatar.initials("@acme/shop-web") == "SW" && Avatar.initials("web-admin") == "WA" && Avatar.initials("atlas") == "A", "ui74 list: avatar initials")
    check(Contrast.avatars.count == 8 && Contrast.avatars.allSatisfy { Contrast.ratio($0, Contrast.white) >= 4.5 }, "ui74 list: avatar colours keep 4.5:1 with white")

    // MARK: Ages, freshness
    let n0 = at(2026, 12, 19, 12)
    check(PendingAge.note(n0.addingTimeInterval(-8 * 86400), now: n0) == L("waiting over a week", "wartet über eine Woche")
          && PendingAge.note(n0.addingTimeInterval(-2 * 86400), now: n0) == L("waiting over a day", "wartet über einen Tag") && PendingAge.note(n0, now: n0) == nil, "ui74 list: pending age in words")
    check(Freshness.note(.veryOld) == L(" (old)", " (alt)") && Freshness.note(.fresh).isEmpty, "ui74 list: freshness in words")

    // MARK: Recent searches
    RecentSearches.add("secret-project", masked: true, ud)
    check(RecentSearches.all(ud).isEmpty, "ui74 list: no recent search while names are hidden")
    RecentSearches.add(" is:failed  x\n", ud); RecentSearches.add("is:failed x", ud)
    check(RecentSearches.all(ud) == ["is:failed x"], "ui74 list: recent search spaces collapsed")
    RecentSearches.add("platform:render is:failed", ud); RecentSearches.add("is:failed platform:render", ud)
    check(RecentSearches.all(ud) == ["is:failed platform:render", "is:failed x"], "ui74 list: recent search order of terms ignored")
    RecentSearches.clear(ud)

    // MARK: Markdown
    var link = proj("shop_web", pending: 1); link.domain = "shop-web.example"
    var failing = proj("api*core"); failing.latestState = "ERROR"
    let md = ListMarkdown.text([link, failing, calm, proj("calm2")], now: n0, onlyChanged: true, masked: false)
    check(md.contains("[shop\\_web](https://shop-web.example) · " + L("1 commit waiting", "1 Commit wartet")), "ui74 list: markdown link, escaped name, plural")
    check(md.contains("- api\\*core · " + L("failed", "fehlgeschlagen")), "ui74 list: markdown names the failure")
    check(md.contains(L("2 more up to date", "2 weitere aktuell")) && !md.contains("- calm"), "ui74 list: markdown only changed")
    check(md.components(separatedBy: "\n")[1].hasPrefix("_" + L("As of ", "Stand ")), "ui74 list: markdown time stamp")
    let mdMasked = ListMarkdown.text([link], now: n0, masked: true)
    check(!mdMasked.contains("shop") && !mdMasked.contains("https://"), "ui74 list: markdown masked has no name or link")
    check(Group74.attentionTitle == L("Needs attention", "Braucht Aufmerksamkeit"), "ui74 list: section title")

    // MARK: Domain chip
    check(DomainChip.text("https://Shop-Web.Example:8443/app") == "shop-web.example", "ui74 list: chip without port, path, upper case")
    check(DomainChip.text("xn--bcher-kva.example") == "bücher.example" && Punycode.decode("mnchen-3ya") == "münchen" && DomainChip.text("xn--zz!.example") == "xn--zz!.example", "ui74 list: punycode shown in Unicode")

    // MARK: Pins
    Pins.toggle("c", ud); Pins.toggle("a", ud); Pins.toggle("b", ud)
    check(Pins.ordered(ud) == ["c", "a", "b"] && Pins.all(ud) == ["a", "b", "c"], "ui74 list: pins keep their order")
    Pins.move(from: IndexSet(integer: 2), to: 0, ud)
    check(Pins.ordered(ud) == ["b", "c", "a"], "ui74 list: pin moved up")
    Pins.move(from: IndexSet(integer: 0), to: 3, ud)
    check(Pins.ordered(ud) == ["c", "a", "b"], "ui74 list: pin moved to the end")
    Pins.prune(keeping: ["a", "b"], ud)
    check(Pins.ordered(ud) == ["a", "b"], "ui74 list: pins pruned")

    // MARK: Rest of the cloud points (375, 399, 426, 427, 1263, 1678, 71)
    check(ListHeadline.line([]) == L("No projects yet.", "Noch keine Projekte."), "ui74 list: empty list is not \"all up to date\"")
    var old = proj("old-wait", pending: 3); old.oldestPendingAt = at(2026, 12, 1, 9)
    var newer = proj("new-wait", pending: 1); newer.oldestPendingAt = at(2026, 12, 10, 9)
    var fail = proj("zz-fail"); fail.latestState = "ERROR"
    var build = proj("yy-build"); build.latestState = "BUILDING"
    let urgentOrder = ListSort.urgent.sorted([proj("b-calm"), newer, build, proj("a-calm"), old, fail]).map(\.name)
    check(fail.failed && build.building && urgentOrder == ["zz-fail", "yy-build", "old-wait", "new-wait", "a-calm", "b-calm"], "ui74 list: needs attention first")
    check(ListSort.allCases.contains(.urgent) && ListSort(rawValue: "urgent") == .urgent && ListSort.urgent.title == L("Needs attention first", "Dringendes zuerst"), "ui74 list: urgent sort offered")
    let evening = at(2026, 12, 16, 21, 30)
    check(SnoozeLength.tomorrow.end(from: evening, calendar: cal) == at(2026, 12, 17, 7) && SnoozeLength.tomorrow.title == L("Until tomorrow morning", "Bis morgen früh"), "ui74 list: until tomorrow morning ends at 7:00")
    check(SnoozeLength.week.end(from: evening, calendar: cal) == at(2026, 12, 23, 21, 30), "ui74 list: one week is seven full days")
    check(ListToast.hiddenCount(2) == L("2 hidden until tomorrow morning", "2 bis morgen früh ausgeblendet"), "ui74 list: hidden count says morning")
    let logURL = LogCache.url
    LogCache.url = FileManager.default.temporaryDirectory.appendingPathComponent("dc-ui74-logs-\(UUID().uuidString).json")
    check(LogCache.count == 0, "ui74 list: no saved logs")
    LogCache.save(BuildLog(lines: ["e"], errorAt: 0), project: "a", deploy: "1", now: evening)
    LogCache.save(BuildLog(lines: ["e"], errorAt: 0), project: "b", deploy: "1", now: evening)
    LogCache.save(BuildLog(lines: ["e"], errorAt: 0), project: "a", deploy: "2", now: evening)
    check(LogCache.count == 2, "ui74 list: saved logs counted per project")
    LogCache.clear(); LogCache.url = logURL
    // Friday 15:30 is fine in both places, 16:00 is late in both.
    check(DeployWarnings.window(now: at(2026, 12, 18, 15, 30), calendar: cal) == nil
          && DayLight.verdict(failed: 0, building: 0, now: at(2026, 12, 18, 15, 30), calendar: cal).reasons.isEmpty
          && DeployWarnings.window(now: at(2026, 12, 18, 16), calendar: cal) != nil
          && DayLight.verdict(failed: 0, building: 0, now: at(2026, 12, 18, 16), calendar: cal).reasons == [.lateWeek]
          && DeployWarnings.fridayFromHour == 16, "ui74 list: one Friday boundary for the warning and the light")
    check(HandoverNote.text(failed: [], waiting: [], building: ["web"], asOf: "9:00").contains(L("Building: web", "Baut: web")), "ui74 list: hand-over says building like the filter")

    // MARK: Selection sheet (308, 317, 320–322, 325, 326)
    var stuck = proj("stuck", pending: 2); stuck.deployable = false
    let chosenSet = [proj("new", pending: 3), proj("same"), stuck]
    let plan = SelectionPlan(chosenSet, canDeploy: { $0.deployable }, reason: { _ in "No Git." })
    check(plan.ready.map(\.id) == ["new"] && plan.current == 1 && plan.blocked.map(\.id) == ["stuck"] && plan.waiting.count == 1, "ui74 list: selection leaves up-to-date projects out")
    check(plan.deployTitle == L("Deploy 1 … (1 up to date)", "1 deployen … (1 aktuell)") && plan.title == L("3 selected", "3 ausgewählt")
          && plan.note == L("1 can't be deployed", "1 nicht deploybar") + ": No Git.", "ui74 list: selection words")
    check(plan.pinTitle(pinned: []) == L("Pin 3", "3 anheften") && plan.allPinned(Set(chosenSet.map(\.key))) && !plan.allPinned(["x"])
          && plan.pinTitle(pinned: Set(chosenSet.map(\.key))) == L("Unpin 3", "3 nicht mehr anheften"), "ui74 list: pin or unpin")
    check(SelectionPlan([proj("same")], canDeploy: { _ in true }).note == L("All selected are up to date.", "Alle gewählten sind aktuell.")
          && SelectionPlan([], canDeploy: { _ in true }).title == L("Select projects", "Projekte auswählen"), "ui74 list: selection notes")
    check(ListToast.hiddenCount(2, .week) == L("2 hidden for 1 week", "2 für 1 Woche ausgeblendet") && ListToast.hiddenCount(2, .tomorrow) == ListToast.hiddenCount(2), "ui74 list: hide toasts per length")

    // MARK: Pull requests (279, 281, 287)
    let prs = [OpenPull(number: 3, title: "a", author: "sam"), OpenPull(number: 5, title: "b", author: "dependabot[bot]", checks: .failed),
               OpenPull(number: 4, title: "c", author: "kim", checks: .running)]
    check(PullOrder.arranged(prs, .newest, hideBots: false).map(\.number) == [5, 4, 3] && PullOrder.arranged(prs, .oldest, hideBots: true).map(\.number) == [3, 4]
          && PullOrder.arranged(prs, .failedFirst, hideBots: false).map(\.number) == [5, 4, 3], "ui74 list: pull order and bots")
    check(PullOrder.masked("Fix shop-web header", name: "Shop-Web", alias: "x7q") == "Fix x7q header" && PullOrder.masked("a", name: "", alias: "b") == "a", "ui74 list: pull title masked")
}

private enum Group74 { static var attentionTitle: String { PhoneProject.Group.attention.title } }

// The headline's deploys of today and `is:vulnerable`.
func runHeadlineAndAlertTests() {
    let utc = TimeZone(identifier: "UTC")!
    let now = ISO8601DateFormatter().date(from: "2026-12-23T12:00:00Z")!
    func feed(at: String, day: String, total: Int?, failed: Int) -> PhoneFeed {
        var f = PhoneFeed(format: PhoneFeed.format, version: 1, at: at)
        f.deploys = .init(day: day, total: total, failed: failed)
        return f
    }
    let t = ListHeadline.today(feed(at: "2026-12-23T11:00:00Z", day: "2026-12-23", total: 324, failed: 262), now: now, timeZone: utc)
    check(t?.total == 324 && t?.failed == 262, "headline: today's deploys from the Mac's feed")
    check(ListHeadline.today(feed(at: "2026-12-23T11:00:00Z", day: "2026-12-22", total: 5, failed: 0), now: now, timeZone: utc) == nil, "headline: yesterday's count is not today's")
    check(ListHeadline.today(feed(at: "2026-12-21T11:00:00Z", day: "2026-12-23", total: 5, failed: 0), now: now, timeZone: utc) == nil, "headline: a stale feed counts nothing")
    check(ListHeadline.today(feed(at: "2026-12-23T11:00:00Z", day: "2026-12-23", total: nil, failed: 0), now: now, timeZone: utc) == nil
          && ListHeadline.today(nil, now: now) == nil, "headline: no count, nothing said")

    var p = PhoneProject(provider: .vercel, id: "a", name: "a")
    p.repo = "o/r"; p.branch = "main"; p.liveSha = "a"; p.headSha = "a"; p.liveState = "READY"; p.latestState = "ERROR"
    check(ListHeadline.line([p], today: (324, 262)) == L("1 failed · 324 deploys today (262 failed)", "1 Fehler · 324 Deploys heute (262 fehlgeschlagen)"), "headline: deploys after what needs a look")
    p.latestState = "READY"
    check(ListHeadline.line([p], today: (1, 0)) == L("Your project is up to date. 1 deploy today.", "Dein Projekt ist aktuell. 1 Deploy heute."), "headline: calm, with one deploy")
    check(ListHeadline.line([], today: (3, 0)) == L("No projects yet.", "Noch keine Projekte."), "headline: no projects, no count")

    let bad = SupplyChain.Alerts(critical: 1), fine = SupplyChain.Alerts()
    func hit(_ q: String, _ a: SupplyChain.Alerts?) -> Bool { ListSearch(q).matches(p, pinned: false, alerts: a) }
    check(hit("is:vulnerable", bad) && !hit("is:vulnerable", fine) && !hit("is:vulnerable", nil), "search: is:vulnerable")
    check(!hit("-is:vulnerable", bad) && hit("-is:vulnerable", fine) && !hit("-is:vulnerable", nil), "search: -is:vulnerable is no all-clear for unknown alerts")
    check(ListSearch("ist:verwundbar").states == ["vulnerable"] && ListSearch("is:vulnerable").needsAlerts && !ListSearch("is:failed").needsAlerts, "search: the term and when alerts are needed")
    check(SupplyChain.alertsNote(repos: ["o/r"], read: [:]) == L("Reading security alerts …", "Sicherheitswarnungen werden gelesen …"), "alerts: still reading")
    check(SupplyChain.alertsNote(repos: ["o/r", "o/s"], read: ["o/r": bad, "o/s": nil])?.contains("1") == true
          && SupplyChain.alertsNote(repos: ["o/r"], read: ["o/r": bad]) == nil, "alerts: says how many are not known")
}
