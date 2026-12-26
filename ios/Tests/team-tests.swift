// Checks of ios/App/TeamRules.swift: the team rules of deploy-center.json as the phone reads them, the same as
// lib/team.sh (observers, freeze, window, approvals). Called from main.swift; ios/Tests/team-rules.sh runs them alone
// (also on Linux). The file in fixtures/team is checked by `deploys team validate` in tests/ios-rule-tests.sh.

import Foundation

func runTeamRuleTests(fixtures: String) {
    let iso = ISO8601DateFormatter()
    func at(_ s: String) -> Date { iso.date(from: s)! }
    let berlin = TimeZone(identifier: "Europe/Berlin")!

    // The file
    let data = FileManager.default.contents(atPath: fixtures + "/team/deploy-center.json") ?? Data()
    let file = TeamRules.parse(data)
    check(file.problems.isEmpty, "team file: the fixture reads without problems \(file.problems)")
    let web = TeamRules.rules(for: "shop-web", in: file), api = TeamRules.rules(for: "shop-api", in: file)
    let docs = TeamRules.rules(for: "shop-docs", in: file), other = TeamRules.rules(for: "not-listed", in: file)
    check(web.approvals == 1 && web.approvalsValidHours == 24, "team file: the defaults reach a project")
    check(api.approvals == 2, "team file: a project's own approvals win")
    check(docs.approvals == 0, "team file: approvals 0 for one project")
    check(other.approvals == 1, "team file: a project not listed gets the defaults")
    check(docs.freeze.count == 2, "team file: freezes add up (the defaults' and the project's)")
    check(TeamRules.rules(for: "shop-playground", in: file).ignored, "team file: ignored")
    check(file.observers.map(\.login) == ["dev-three", "dev-four"], "team file: observers, plain and with until")
    check(TeamRules.parse(Data("[1]".utf8)).problems == ["not a JSON object"], "team file: not an object")
    check(!TeamRules.parse(Data(#"{"approvals": "2"}"#.utf8)).problems.isEmpty, "team file: approvals as text is a problem")
    check(!TeamRules.parse(Data(#"{"approvals": true}"#.utf8)).problems.isEmpty, "team file: approvals true is a problem, not 1")
    check(!TeamRules.parse(Data(#"{"approvals": 11}"#.utf8)).problems.isEmpty, "team file: approvals over 10 is a problem")
    check(!TeamRules.parse(Data(#"{"freeze": {"from": "2026-12-24"}}"#.utf8)).problems.isEmpty, "team file: a freeze without to")
    check(!TeamRules.parse(Data(#"{"window": {"days": ["monday"]}}"#.utf8)).problems.isEmpty, "team file: a day that is not mon … sun")
    check(TeamRules.parse(Data([0xEF, 0xBB, 0xBF] + Array(#"{"approvals": 1}"#.utf8))).problems.isEmpty, "team file: a BOM is read")
    check(!TeamRules.parse(Data(repeating: 0x20, count: TeamRules.maxBytes + 1)).problems.isEmpty, "team file: too large")
    check(TeamRules.parse(Data(#"{"approvals": 1, "something": {"new": true}}"#.utf8)).problems.isEmpty, "team file: an unknown key is left alone")

    // Observers
    check(TeamRules.isObserver("Dev-Three", file.observers, now: at("2027-03-01T00:00:00Z")), "observers: any case")
    check(TeamRules.isObserver("dev-four", file.observers, now: at("2026-12-31T23:59:00Z")), "observers: until counts the whole day")
    check(!TeamRules.isObserver("dev-four", file.observers, now: at("2027-01-01T00:00:01Z")), "observers: after until, no longer")
    check(TeamRules.isObserver("x", [.init(login: "x", until: "soon")], now: Date()), "observers: an until that cannot be read keeps counting")
    check(!TeamRules.isObserver("dev-one", file.observers, now: Date()), "observers: someone else")

    // Freeze: 24 to 26 December in Berlin, both days whole.
    check(TeamRules.activeFreeze(web.freeze, now: at("2026-12-23T22:59:00Z")) == nil, "freeze: 23:59 in Berlin the day before is open")
    check(TeamRules.activeFreeze(web.freeze, now: at("2026-12-23T23:00:00Z"))?.reason == "Holidays", "freeze: midnight in Berlin closes")
    check(TeamRules.activeFreeze(web.freeze, now: at("2026-12-26T22:59:00Z")) != nil, "freeze: the last day is whole")
    check(TeamRules.activeFreeze(web.freeze, now: at("2026-12-26T23:00:00Z")) == nil, "freeze: open again after it")
    check(TeamRules.activeFreeze(docs.freeze, now: at("2027-01-15T23:00:00Z")) != nil, "freeze: HH:MM includes that minute (UTC)")
    check(TeamRules.activeFreeze(docs.freeze, now: at("2027-01-15T23:01:00Z")) == nil, "freeze: and not the next")
    check(TeamRules.activeFreeze([.init(from: "2026-01-01", to: "2026-01-01", tz: "Mars/Olympus")], now: at("2030-01-01T00:00:00Z")) != nil,
          "freeze: an unknown time zone closes")

    // Window: Mon–Thu 09:00–16:00 Berlin; 22:00–02:00 UTC over midnight.
    let w = api.window!
    check(TeamRules.windowOpen(w, now: at("2027-01-04T08:00:00Z")), "window: Monday 09:00 Berlin is open")
    check(!TeamRules.windowOpen(w, now: at("2027-01-04T07:59:00Z")), "window: 08:59 is closed")
    check(!TeamRules.windowOpen(w, now: at("2027-01-04T15:00:00Z")), "window: 16:00 is closed (the end is not included)")
    check(!TeamRules.windowOpen(w, now: at("2027-01-08T10:00:00Z")), "window: Friday is closed")
    let night = TeamRules.rules(for: "shop-night", in: file).window!
    check(TeamRules.windowOpen(night, now: at("2027-01-04T23:30:00Z")) && TeamRules.windowOpen(night, now: at("2027-01-05T01:59:00Z")), "window: over midnight")
    check(!TeamRules.windowOpen(night, now: at("2027-01-05T02:00:00Z")), "window: over midnight ends at 02:00")
    check(TeamRules.windowOpen([.init(from: "09:00", to: "10:00")], now: at("2027-01-04T08:30:00Z"), local: berlin), "window: no tz is this phone's zone")
    check(!TeamRules.windowOpen([.init(from: "00:00", to: "24:00", tz: "Nowhere/Land")], now: Date()), "window: an unknown time zone is closed")
    check(TeamRules.windowOpen([.init(dates: ["2027-01-04"])], now: at("2027-01-04T12:00:00Z"), local: TimeZone(identifier: "UTC")!), "window: dates")

    // Approvals: reviews
    let head = "3f2a9c1d4e5f60718293a4b5c6d7e8f901234567"
    var pr = TeamRules.Pull(number: 42, url: "https://github.com/acme/shop/pull/42", head: head)
    pr.reviews = [
        .init(login: "dev-two", state: "APPROVED", commitID: head, submittedAt: "2027-01-04T08:00:00Z"),
        .init(login: "dev-one", state: "APPROVED", commitID: head, submittedAt: "2027-01-04T08:01:00Z"),          // the deployer
        .init(login: "dev-five", state: "APPROVED", commitID: head, submittedAt: "2027-01-04T07:00:00Z"),
        .init(login: "dev-five", state: "CHANGES_REQUESTED", commitID: head, submittedAt: "2027-01-04T07:30:00Z"),
        .init(login: "dev-six", state: "APPROVED", commitID: "0000000", submittedAt: "2027-01-04T07:00:00Z"),   // an older head
        .init(login: "dev-seven", state: "APPROVED", commitID: head, submittedAt: "2027-01-04T07:00:00Z"),
        .init(login: "dev-seven", state: "COMMENTED", commitID: head, submittedAt: "2027-01-04T09:00:00Z"),
    ]
    let byReview = TeamRules.fromReviews([pr], me: "DEV-ONE")
    check(byReview.map(\.user) == ["dev-seven", "dev-two"], "approvals: newest review per person, not the deployer, of the head, comments do not count (\(byReview.map(\.user)))")
    check(byReview.first?.via == "review on PR #42", "approvals: says where it came from")

    // Approvals: labels
    var labelled = TeamRules.Pull(number: 43, url: nil, head: nil, labels: ["deploy-approved-by:dev-two", "deploy-approved-by:dev-eight", "deploy-approved-by:dev-one"])
    labelled.reviews = []
    let issues = [TeamRules.Issue(number: 7, url: nil, title: "Release 3f2a9c1d4e5f", body: "", labels: ["deploy-approved-by:dev-nine"]),
                  TeamRules.Issue(number: 8, url: nil, title: "Release 3f2a9c1", body: "", labels: ["deploy-approved-by:dev-ten"])]
    let named = TeamRules.naming(issues, sha: head)
    check(named.map(\.number) == [7], "approvals: an issue names the commit by 12 characters, not 7")
    let events: [Int: [TeamRules.LabelEvent]] = [
        43: [.init(label: "deploy-approved-by:dev-two", actor: "dev-two", createdAt: "2027-01-04T08:00:00Z"),
             .init(label: "deploy-approved-by:dev-eight", actor: "dev-one", createdAt: "2027-01-04T08:00:00Z"),   // set by someone else
             .init(label: "deploy-approved-by:dev-one", actor: "dev-one", createdAt: "2027-01-04T08:00:00Z")],
        7: [.init(label: "deploy-approved-by:dev-nine", actor: "dev-nine", createdAt: nil)],
    ]
    let byLabel = TeamRules.fromLabels(pulls: [labelled], issues: named, events: events, me: "dev-one")
    check(byLabel.map(\.user) == ["dev-nine", "dev-two"], "approvals: a label counts only when its person added it, never the deployer's (\(byLabel.map(\.user)))")

    // Who may push, one per person
    let all = byReview + byLabel
    let kept = TeamRules.counted(all, canPush: ["dev-two", "DEV-NINE"])
    check(kept.map(\.user) == ["dev-nine", "dev-two"], "approvals: only people who may push, once each (\(kept.map(\.user)))")
    check(kept.first { $0.user == "dev-two" }?.via == "review on PR #42", "approvals: the review is kept before the label")

    // Expiry
    let e = TeamRules.expire(kept, validHours: 24, now: at("2027-01-05T09:00:00Z"))
    check(e.have.isEmpty && e.expired.map(\.0.user) == ["dev-nine", "dev-two"] && e.expired.map(\.1) == [nil, 25],
          "approvals: older than approvalsValidHours expire, and one without a time does not count")
    check(TeamRules.expire(kept, validHours: nil, now: at("2030-01-01T00:00:00Z")).have.count == 2, "approvals: no expiry without approvalsValidHours")

    // The decision
    let monday = at("2027-01-04T10:00:00Z")
    let timed = kept.map { TeamRules.Approval(user: $0.user, via: $0.via, url: $0.url, at: $0.at ?? "2027-01-04T09:00:00Z") }
    var d = TeamRules.decide(.deploy(production: true), project: "shop-web", rules: web, login: "dev-one", approvals: .found(timed), now: monday)
    check(d.allowed && d.need == 1 && d.have.count == 2, "decide: approved")
    d = TeamRules.decide(.deploy(production: true), project: "shop-api", rules: api, login: "dev-one", approvals: .found([kept[0]]), now: monday)
    check(!d.allowed && d.codes == ["approvals.missing"], "decide: two needed, one found")
    d = TeamRules.decide(.deploy(production: true), project: "shop-web", rules: web, login: "dev-one", approvals: .unreadable("rate limit"), now: monday)
    check(!d.allowed && d.codes == ["approvals.unreadable"] && d.reasons[0].contains("rate limit"), "decide: GitHub unreadable is not no approvals")
    d = TeamRules.decide(.deploy(production: true), project: "shop-web", rules: web, login: "dev-one", approvals: nil, now: monday)
    check(!d.allowed && d.codes == ["approvals.unreadable"], "decide: approvals not checked yet")
    d = TeamRules.decide(.deploy(production: false), project: "shop-web", rules: web, login: "dev-one", approvals: nil, now: monday)
    check(d.allowed, "decide: a preview needs no approval")
    d = TeamRules.decide(.deploy(production: true), project: "shop-docs", rules: docs, login: "dev-one", approvals: nil, now: monday)
    check(d.allowed && d.need == 0, "decide: approvals 0")
    d = TeamRules.decide(.deploy(production: true), project: "shop-web", rules: web, login: "dev-three", approvals: .found(kept), now: monday)
    check(!d.allowed && d.codes == ["observer"], "decide: an observer cannot deploy")
    d = TeamRules.decide(.rollback, project: "shop-web", rules: web, login: "dev-three", approvals: nil, now: monday)
    check(!d.allowed && d.codes == ["observer"], "decide: nor roll back")
    d = TeamRules.decide(.rollback, project: "shop-web", rules: web, login: "dev-one", approvals: nil, now: at("2026-12-25T10:00:00Z"))
    check(d.allowed, "decide: a rollback goes through a freeze (it undoes a bad deploy)")
    d = TeamRules.decide(.deploy(production: true), project: "shop-web", rules: web, login: nil, approvals: .found(kept), now: monday)
    check(!d.allowed && d.codes == ["login.unknown"], "decide: observers listed and no login known: refused")
    d = TeamRules.decide(.deploy(production: true), project: "shop-web", rules: web, login: "dev-one", approvals: .found(kept), now: at("2026-12-25T10:00:00Z"))
    check(!d.allowed && d.codes == ["freeze"] && d.reasons[0].contains("Holidays"), "decide: frozen, with the reason")
    d = TeamRules.decide(.deploy(production: true), project: "shop-api", rules: api, login: "dev-one", approvals: .found(kept), now: at("2027-01-08T10:00:00Z"))
    check(!d.allowed && d.codes == ["window"], "decide: outside the window")
    d = TeamRules.decide(.deploy(production: true), project: "shop-api", rules: api, login: "dev-one", approvals: .found(timed), now: monday)
    check(d.allowed, "decide: inside the window with two approvals")
    d = TeamRules.decide(.deploy(production: true), project: "shop-api", rules: api, login: "dev-one", approvals: .found(kept), now: monday)
    check(!d.allowed && d.expired == ["dev-nine (\(kept[0].via), \(TeamRules.ageText(nil)))"], "decide: of two approvals one has no time and does not count")
    var broken = web; broken.problems = ["approvals: must be a whole number from 0 to 10"]
    d = TeamRules.decide(.deploy(production: true), project: "shop-web", rules: broken, login: "dev-one", approvals: .found(kept), now: monday)
    check(!d.allowed && d.codes == ["file"], "decide: a file with errors refuses (fail closed)")
    d = TeamRules.decide(.cancel, project: "shop-web", rules: broken, login: "dev-one", approvals: nil, now: monday)
    check(d.allowed, "decide: a cancel is always allowed for a deployer")
    d = TeamRules.decide(.deploy(production: true), project: "shop-web", rules: web, login: "dev-one",
                         approvals: .found([.init(user: "dev-two", via: "review on PR #42", at: "2027-01-01T00:00:00Z")]), now: monday)
    check(!d.allowed && d.expired.count == 1 && d.reasons[0].contains("24"), "decide: an expired approval is named")

    // approvalsFromGroups (IDEEN-74 item 189), as lib/team-approvals.sh team_groups
    let gf = TeamRules.parse(Data(#"{"approvals":1,"approverGroups":{"dev":["Dev-Two","dev-nine"],"ops":["ops-one"]},"projects":{"shop-api":{"approvalsFromGroups":2}}}"#.utf8))
    let ga = TeamRules.rules(for: "shop-api", in: gf), gw = TeamRules.rules(for: "shop-web", in: gf)
    check(gf.problems.isEmpty && ga.approvalsFromGroups == 2 && gw.approvalsFromGroups == 0, "groups: read per project \(gf.problems)")
    let devs: [TeamRules.Approval] = [.init(user: "dev-two", via: "review on PR #42", at: nil), .init(user: "dev-nine", via: "label", at: nil)]
    check(TeamRules.groupsCovered(devs, groups: ga.approverGroups) == ["dev"], "groups: logins match in any case")
    d = TeamRules.decide(.deploy(production: true), project: "shop-api", rules: ga, login: "dev-one", approvals: .found(devs), now: monday)
    check(!d.allowed && d.codes == ["approvals.groups"] && d.need == 2 && d.reasons[0].contains("Still open: ops"), "groups: two approvals from one group are refused")
    d = TeamRules.decide(.deploy(production: true), project: "shop-api", rules: ga, login: "dev-one",
                         approvals: .found([devs[0], .init(user: "OPS-ONE", via: "review on PR #42", at: nil)]), now: monday)
    check(d.allowed && d.groups == ["dev", "ops"], "groups: one from each group goes through")
    d = TeamRules.decide(.deploy(production: true), project: "shop-api", rules: ga, login: "dev-one", approvals: .found([devs[0]]), now: monday)
    check(!d.allowed && d.codes == ["approvals.missing"] && d.reasons[0].contains("needs 2"), "groups: it needs as many approvals as groups")
    let gbad = TeamRules.parse(Data(#"{"approverGroups":{"dev":["dev-two", "@acme"]},"approvalsFromGroups":2}"#.utf8))
    let gr = TeamRules.rules(for: "shop-web", in: gbad)
    check(gr.problems.count == 2 && gr.problems.contains { $0.contains("not a GitHub login") } && gr.problems.contains { $0.contains("names 1 group(s)") },
          "groups: a team name and more groups than named are problems (fail closed) \(gr.problems)")
    // GitHub teams in approverGroups and observers, as lib/team-approvals.sh and lib/team.sh count them.
    let teams = ["dev": ["@Acme/Dev"], "ops": ["@acme/ops"]]
    let both = [TeamRules.Approval(user: "Dev-Two", via: "review on PR #1", at: nil)]
    check(TeamRules.groupsCovered(both, groups: teams, members: ["@acme/dev": ["dev-two"], "@acme/ops": ["dev-two"]]) == ["dev"],
          "group teams: one person in both teams covers one group only")
    check(TeamRules.groupsCovered(both, groups: teams, members: ["@acme/ops": ["dev-two"]]) == ["ops"], "group teams: a team not read counts nobody")
    let watching = [TeamRules.Observer(login: "@Acme/Interns")]
    check(TeamRules.isObserver("Dev-One", watching, now: Date(), members: ["@acme/interns": ["dev-one"]]), "observer team: a member")
    check(!TeamRules.isObserver("dev-one", watching, now: Date(), members: ["@acme/interns": []]), "observer team: not a member")
    check(TeamRules.isObserver("dev-one", watching, now: Date()), "observer team: not readable counts as observer")
    let twice = TeamRules.parse(Data(#"{"approverGroups":{"dev":["dev-two"],"ops":["Dev-Two","ops-one"]},"approvalsFromGroups":2}"#.utf8))
    check(twice.problems == ["approverGroups: dev-two is in dev and ops; a person belongs to one group"], "groups: one person in two groups is a problem \(twice.problems)")

    // freezeExempt and requireRollbackPlan: tests/fixtures/team/files/acme/freeze/deploy-center.json, read as lib/team.sh reads it
    let cmData = FileManager.default.contents(atPath: fixtures + "/../../../tests/fixtures/team/files/acme/freeze/deploy-center.json") ?? Data()
    let cm = TeamRules.parse(cmData)
    check(cm.problems.isEmpty && !cmData.isEmpty, "change management: the CLI's fixture reads \(cm.problems)")
    let site = TeamRules.rules(for: "site", in: cm), app = TeamRules.rules(for: "app", in: cm), help = TeamRules.rules(for: "help", in: cm)
    check(site.freeze.isEmpty && app.freeze.map(\.reason) == ["Year end"] && help.freeze.map(\.reason) == ["Own"], "freezeExempt: as lib/team.sh")
    check(app.requireRollbackPlan && app.rollbackMaxDays == 30 && !help.requireRollbackPlan, "requireRollbackPlan: the default, lowered for one project")
    let now = at("2026-11-10T10:00:00Z")
    check(TeamRules.rollbackMissing(app, lastLive: nil, now: now)?.contains("last 30 days") == true, "requireRollbackPlan: none in the history")
    check(TeamRules.rollbackMissing(app, lastLive: at("2026-09-01T10:00:00Z"), now: now) != nil, "requireRollbackPlan: too old")
    check(TeamRules.rollbackMissing(app, lastLive: at("2026-11-02T10:00:00Z"), now: now) == nil, "requireRollbackPlan: young enough")
    check(TeamRules.rollbackMissing(help, lastLive: nil, now: now) == nil, "requireRollbackPlan: off")
    check(!TeamRules.parse(Data(#"{"requireRollbackPlan": "yes", "projects": {"a": {"freezeExempt": 1}}}"#.utf8)).problems.isEmpty, "requireRollbackPlan, freezeExempt: wrong types are problems")
    check(TeamRules.rules(for: "x", in: TeamRules.parse(Data(#"{"requireRollbackPlan": true}"#.utf8))).requireRollbackPlan, "requireRollbackPlan: true, any age")

    // Ideas 74 items 217, 236, 237: more approvals on a weekday (in the file's zone) and from the phone, never fewer.
    let byDay = TeamRules.parse(Data(#"{"approvals": 1, "approvalsByDay": {"fri": 2, "sat": 3, "tz": "Europe/Berlin"}, "iphone": {"approvals": 2}, "projects": {"web": {"approvalsByDay": {"mon": 0}}, "api": {"iphone": {"approvals": 0}}}}"#.utf8))
    check(byDay.problems.isEmpty, "approvalsByDay, iphone.approvals: read without problems (\(byDay.problems))")
    let shop = TeamRules.rules(for: "shop", in: byDay)
    let friNoon = at("2026-11-13T11:00:00Z"), friLateUTC = at("2026-11-13T23:30:00Z"), tueNoon = at("2026-11-10T11:00:00Z")
    check(TeamRules.approvalsNeeded(shop, now: friNoon, onPhone: false) == 2, "approvalsByDay: friday asks for 2")
    check(TeamRules.approvalsNeeded(shop, now: friLateUTC, onPhone: false) == 3, "approvalsByDay: friday 23:30 UTC is saturday in Berlin")
    check(TeamRules.approvalsNeeded(shop, now: tueNoon, onPhone: false) == 1, "approvalsByDay: another day keeps approvals")
    check(TeamRules.approvalsNeeded(shop, now: tueNoon, onPhone: true) == 2, "iphone.approvals: the phone asks for more")
    check(TeamRules.approvalsNeeded(shop, now: friLateUTC, onPhone: true) == 3, "iphone.approvals: the higher of the two")
    check(TeamRules.approvalsNeeded(TeamRules.rules(for: "web", in: byDay), now: friNoon, onPhone: false) == 1, "approvalsByDay: a project's entry replaces the top one")
    check(TeamRules.approvalsNeeded(TeamRules.rules(for: "web", in: byDay), now: at("2026-11-09T11:00:00Z"), onPhone: false) == 1, "approvalsByDay: 0 on a day never lowers approvals")
    check(TeamRules.approvalsNeeded(TeamRules.rules(for: "api", in: byDay), now: tueNoon, onPhone: true) == 1, "iphone.approvals 0: approvals still count")
    let badDay = TeamRules.parse(Data(#"{"approvalsByDay": {"friday": 1, "fri": 11, "tz": "Mars/Base"}, "iphone": {"approvals": true}, "projects": {"a": {"approvalsByDay": [2]}}}"#.utf8)).problems
    check(badDay.contains("approvalsByDay.friday: unknown key") && badDay.contains("approvalsByDay.fri: must be a whole number from 0 to 10")
          && badDay.contains("approvalsByDay.tz: a known time zone such as Europe/Berlin") && badDay.contains("iphone.approvals: must be a whole number from 0 to 10")
          && badDay.contains { $0.hasSuffix("approvalsByDay: must be an object") }, "approvalsByDay, iphone.approvals: wrong values are problems (\(badDay))")
}
