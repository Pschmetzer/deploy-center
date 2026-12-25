// Checks of ios/App/ListQuery.swift and ListMore.swift (the list's own logic). Called from main.swift.

import Foundation

func runListTests() {
    func proj(_ id: String, repo: String? = nil, pending: Int? = nil, oldest: Date? = nil, state: String? = "READY") -> PhoneProject {
        var p = PhoneProject(provider: .vercel, id: id, name: id)
        p.repo = repo; p.branch = "main"; p.deployable = true; p.pendingCommits = pending; p.oldestPendingAt = oldest
        p.liveSha = "a"; p.headSha = pending == nil ? "a" : "b"; p.liveState = state; p.latestState = state
        return p
    }
    let now = Date()
    // Repository groups
    let all = [proj("a", repo: "x/quiet"), proj("b", repo: "x/busy", pending: 3), proj("c", repo: "x/busy", pending: 2), proj("d"), proj("e", repo: "x/alpha")]
    let g = RepoGroups.groups(all)
    check(g.map(\.repo) == ["x/busy", "x/alpha", "x/quiet", RepoGroups.noRepo], "repo groups: waiting first, no repo last")
    check(g[0].commits == 5 && g[0].line == L("2 projects · 5 commits waiting", "2 Projekte · 5 Commits warten"), "repo groups: line")
    let ud = UserDefaults(suiteName: "ios-tests-list-\(UUID().uuidString)")!
    RepoGroups.toggle("x/busy", ud); check(RepoGroups.collapsed(ud) == ["x/busy"], "repo groups: collapse remembered")
    RepoGroups.toggle("x/busy", ud); check(RepoGroups.collapsed(ud).isEmpty, "repo groups: expand again")
    // The iPad's leading column
    let groups: [SidebarGroup] = [.all, .waiting, .building, .failed, .pinned, .host(.render), .repo("x/busy"), .repo(RepoGroups.noRepo)]
    check(groups.allSatisfy { SidebarGroup(raw: $0.raw) == $0 } && SidebarGroup(raw: "") == .all && SidebarGroup(raw: "host:nobody") == .all, "sidebar: kept per window")
    check(groups.map { $0.count(all, pins: ["Vercel/a"], running: ["Vercel/d"], away: []) } == [5, 2, 1, 0, 1, 0, 2, 1], "sidebar: counts per group")
    check(SidebarGroup.waiting.count(all, pins: [], running: [], away: ["Vercel/b"]) == 1, "sidebar: a hidden project is not counted")
    // Snooze lengths
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let noon = Date(timeIntervalSince1970: 1_766_059_200)   // 2025-12-18 12:00 UTC
    check(SnoozeLength.hour.end(from: noon, calendar: cal) == noon.addingTimeInterval(3600), "snooze: hour")
    check(SnoozeLength.tomorrow.end(from: noon, calendar: cal) == cal.startOfDay(for: noon).addingTimeInterval(86400 + 7 * 3600), "snooze: tomorrow morning, 7:00")
    check(SnoozeLength.week.end(from: noon, calendar: cal) == noon.addingTimeInterval(7 * 86400), "snooze: a full week from now")
    Snooze.hide("Vercel/a", for: .hour, now: noon, ud)
    check(Snooze.active(now: noon, ud).count == 1 && Snooze.active(now: noon.addingTimeInterval(7200), ud).isEmpty, "snooze: expires")
    check(Snooze.summary([:], now: noon) == nil && Snooze.summary(Snooze.active(now: noon, ud), now: noon) != nil, "snooze: summary")
    // Undo of "hide", show one, slow loading (IDEEN-74 ui 61, 126, 147, 148)
    let before = Snooze.active(now: noon, ud)
    Snooze.hide("Vercel/b", for: .week, now: noon, ud)
    check(Snooze.active(now: noon, ud).count == 1 + before.count, "snooze: second hidden")
    Snooze.show("Vercel/b", now: noon, ud)
    check(Snooze.active(now: noon, ud) == before, "snooze: show one again")
    Snooze.hide("Vercel/b", for: .week, now: noon, ud); Snooze.restore(before, ud)
    check(Snooze.active(now: noon, ud) == before, "snooze: undo restores the set before")
    check(ListToast.hidden("Atlas") == L("Atlas hidden until tomorrow morning", "Atlas bis morgen früh ausgeblendet"), "toast: hidden text")
    check(SlowLoad.stage(seconds: 3) == .normal && SlowLoad.stage(seconds: 10) == .slow && SlowLoad.stage(seconds: 31) == .stuck, "slow load: 10 s and 30 s")
    check(DeployAllLabel.text(2, host: "Render") == L("Deploy all 2 waiting on Render …", "Alle 2 wartenden auf Render deployen …"), "deploy all: names the host")
    check(DeployAllLabel.text(3, host: nil) == L("Deploy all 3 waiting …", "Alle 3 wartenden deployen …"), "deploy all: no host")
    check(ListToast.pinned(3) == L("3 pinned", "3 angeheftet"), "toast: pinned")
    let pinsBefore = Pins.all(ud); Pins.toggle("Vercel/z", ud); Pins.restore(pinsBefore, ud)
    check(Pins.all(ud) == pinsBefore, "pins: undo restores the set")
    // Avatar
    check(Avatar.letter("  -atlas") == "A" && Avatar.letter("") == "?" && Avatar.letter("9lives") == "9", "avatar: letter")
    check(Avatar.colorIndex("Vercel/a") == Avatar.colorIndex("Vercel/a") && (0..<8).contains(Avatar.colorIndex("Render/xyz")), "avatar: stable colour")
    // Ages
    check(PendingAge.level(nil) == .fresh && PendingAge.level(now.addingTimeInterval(-2 * 86400), now: now) == .aging
          && PendingAge.level(now.addingTimeInterval(-8 * 86400), now: now) == .stale, "pending age: levels")
    check(Freshness.level(nil) == .never && Freshness.level(now.addingTimeInterval(-60), now: now) == .fresh
          && Freshness.level(now.addingTimeInterval(-1800), now: now) == .old && Freshness.level(now.addingTimeInterval(-7200), now: now) == .veryOld, "freshness: levels")
    check(ListSearch("is:stale").matches(proj("s", pending: 1, oldest: now.addingTimeInterval(-9 * 86400)), pinned: false, masked: false)
          && !ListSearch("is:stale").matches(proj("t", pending: 1, oldest: now), pinned: false, masked: false), "query: is:stale")
    // Recent searches
    RecentSearches.add("render", ud); RecentSearches.add("a", ud); RecentSearches.add("Is:failed", ud); RecentSearches.add("RENDER", ud)
    check(RecentSearches.all(ud) == ["RENDER", "Is:failed"], "recent searches: newest first, no duplicates, no one-letter")
    for i in 0..<9 { RecentSearches.add("term\(i)", ud) }
    check(RecentSearches.all(ud).count == RecentSearches.limit, "recent searches: limit")
    RecentSearches.clear(ud); check(RecentSearches.all(ud).isEmpty, "recent searches: clear")
    // Markdown, description, domain
    let md = ListMarkdown.text(all)
    check(md.contains("### ") && md.contains("- b · ") && md.hasPrefix("**"), "markdown: sections and rows")
    check(QueryDescription.text(ListSearch("is:failed platform:render shop")) == "is:failed platform:render “shop”", "query description")
    check(DomainChip.text("https://www.example.test/") == "example.test" && DomainChip.text("  ") == nil && DomainChip.text(nil) == nil, "domain chip")
    // "New since your last visit": the new rows first, a line before the first seen one.
    let visit = now.addingTimeInterval(-3600)
    let seenRow = proj("old", pending: 1, oldest: now.addingTimeInterval(-7200)), newRow = proj("new", pending: 1, oldest: now.addingTimeInterval(-60))
    var fresh = newRow; fresh.headAt = now.addingTimeInterval(-60)
    var stale = seenRow; stale.headAt = now.addingTimeInterval(-7200)
    let split = SinceVisit.divided([stale, fresh], since: visit)
    check(split.rows.map(\.key) == [fresh.key, stale.key] && split.divider == stale.key, "divider: new first, the line before the seen one")
    check(SinceVisit.divided([stale], since: visit).divider == nil && SinceVisit.divided([fresh], since: visit).divider == nil
          && SinceVisit.divided([stale, fresh], since: nil).rows.map(\.key) == [stale.key, fresh.key], "divider: none when all new, all seen or no visit")
    // The autofix mark: only for a listed project and while the Mac's note is fresh.
    check(DetailStatus.autofixing(["Vercel/a"], key: "Vercel/a", noteAt: now, now: now)
          && !DetailStatus.autofixing(["Vercel/a"], key: "Vercel/b", noteAt: now, now: now) && !DetailStatus.autofixing(nil, key: "Vercel/a", noteAt: now, now: now)
          && !DetailStatus.autofixing(["Vercel/a"], key: "Vercel/a", noteAt: now.addingTimeInterval(-90_000), now: now), "autofix mark: listed and fresh")
    // Needs attention first: failures, then what a freeze holds, then waiting.
    let oldWait = proj("w-old", pending: 1, oldest: now.addingTimeInterval(-9000)), held = proj("w-held", pending: 1, oldest: now.addingTimeInterval(-60))
    let broken = proj("z-failed", state: "ERROR")
    check(broken.failed && ListSort.urgent.sorted([proj("calm"), oldWait, held, broken], frozen: [held.key, broken.key, "Vercel/calm"]).map(\.id)
          == ["z-failed", "w-held", "w-old", "calm"], "attention order: failed, then frozen, then waiting")
    check(ListSort.urgent.sorted([held, oldWait]).map(\.id) == ["w-old", "w-held"], "attention order: no freeze, the longest wait first")
    // Many projects (-demoProjects 200): every row its own, and what the list and its cache hold stays small.
    let many = DemoData.projects(count: 200, now: now)
    check(many.count == 200 && Set(many.map(\.key)).count == 200 && Set(many.map(\.shownName)).count == 200, "200 projects: each its own key and name")
    check(Array(many.prefix(6)).map(\.key) == DemoData.projects(now: now).map(\.key) && DemoData.projects(count: 0, now: now).count == 6, "200 projects: the six come first")
    let cached = (try? JSONEncoder().encode(many))?.count ?? .max
    check(cached < 400_000, "200 projects: the saved list stays under 400 KB (\(cached) bytes)")
    let repos = RepoGroups.groups(many), same = SameChanges.firstOf(ListSort.urgent.sorted(many))
    check(repos.reduce(0) { $0 + $1.projects.count } == 200 && same.count < 200, "200 projects: grouped without loss")
}
