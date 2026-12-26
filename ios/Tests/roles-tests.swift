// Checks of roles, observers, rights and identities on the iPhone (ideas 74 B and H): Roles.swift, BreakGlass.swift,
// AdminPin.swift, EnvProtection.swift, TeamFileCache, the owner search and the snapshot's role (runRolesTests()); and the
// identity part of Roles.swift, AccountIdentity.swift, ProviderAccess.swift and allowedEmailDomains of ManagedConfig.swift
// (runRolesTests(fixtures:)), against ios/Tests/fixtures/identity/cases.json, the same file tests/x/identity.sh gives
// `deploys identity`. Made-up logins only. Called from main.swift; ios/Tests/team-rules.sh runs the second alone (also on Linux).

import Foundation

func runRolesTests() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    typealias A = Roles.Action

    // RoleWatch: what is noted and when the person is told.
    check({ let c = Roles.change(seen: nil, now: .admin); return c.save == true && c.from == nil }(), "role watch: the first start notes the role and says nothing")
    check({ let c = Roles.change(seen: "admin", now: .admin); return c.save == false && c.from == nil }(), "role watch: no change, nothing written")
    check({ let c = Roles.change(seen: "admin", now: .viewer); return c.save == true && c.from == .admin }(), "role watch: a change is noted and told")
    check({ let c = Roles.change(seen: "gone-role", now: .viewer); return c.save == true && c.from == nil }(), "role watch: an unknown old role is replaced without a note")

    // B82, B83, B84: one place decides, every action listed
    check(A.allCases.count == 9 && A.allCases.allSatisfy { !Roles.may(.viewer, $0) }, "roles: an observer may do none of the actions")
    check(A.allCases.filter { Roles.may(.deployer, $0) } == A.allCases.filter { $0 != .changePolicy }, "roles: a deployer may do everything but change the policy")
    check(A.allCases.allSatisfy { Roles.may(.admin, $0) }, "roles: an admin may do everything")
    // B103, B131
    check(Roles.may(.releaseManager, .deploy) && Roles.may(.releaseManager, .promote) && !Roles.may(.releaseManager, .bulkDeploy), "roles: the release manager deploys production, one at a time")
    check(Roles.may(.developer, .preview) && !Roles.may(.developer, .deploy) && !Roles.may(.developer, .rollback), "roles: a developer deploys previews only")
    check(Roles.may(.emergency, .rollback) && Roles.may(.emergency, .cancel) && !Roles.may(.emergency, .deploy) && !Roles.may(.emergency, .preview), "roles: emergency rolls back, deploys nothing")
    // B160
    check(Roles.Role.allCases.allSatisfy { !$0.help.isEmpty && !$0.name.isEmpty }, "roles: every role has a name and a help text")

    // B96, B97, B95
    let mdmViewer = Roles.effective([(.mdm, .viewer), (.local, .admin)])
    check(mdmViewer.role == .viewer && mdmViewer.source == .mdm && mdmViewer.allowed.isEmpty, "roles: the MDM's observer wins over a local admin")
    let mixed = Roles.effective([(.local, .emergency), (.project, .developer)])
    check(mixed.allowed == [.cancel] && mixed.role == .emergency, "roles: the strictest wins, as the rights both leave")
    check(Roles.effective([]).role == .deployer && Roles.effective([]).may(.deploy), "roles: no role set, the app as before")
    check(Roles.effective([(.mdm, .viewer), (.teamFile, .viewer)]).source == .mdm, "roles: of two as strict, the MDM is named")
    check(Roles.current(managed: ManagedConfig.read(["role": "viewer"]), local: .admin).source == .mdm, "roles: current reads the MDM's role")
    check(Roles.current(managed: ManagedConfig(), local: nil, teamObserver: true).role == .viewer, "roles: an observer in deploy-center.json looks only")
    check(Roles.Source.allCases.allSatisfy { !$0.name.isEmpty }, "roles: every source has a name")

    // B104, B105
    let map = ["shop-*": "deployer", "vercel:shop-api": "releaseManager", "shop-docs": "developer", "*": "viewer", "odd-*": "superuser"]
    check(Roles.projectRole(platform: "Vercel", name: "shop-web", map: map) == .deployer, "roles: the longest prefix")
    check(Roles.projectRole(platform: "Vercel", name: "shop-api", map: map) == .releaseManager, "roles: platform:name first")
    check(Roles.projectRole(platform: "Render", name: "shop-docs", map: map) == .developer, "roles: the exact name over a prefix")
    check(Roles.projectRole(platform: "Render", name: "blog", map: map) == .viewer, "roles: * for the rest")
    check(Roles.projectRole(platform: "Render", name: "odd-one", map: map) == .viewer, "roles: an unknown role name gives no rights")
    check(Roles.projectRole(platform: "Render", name: "x", map: [:]) == nil, "roles: no map, no project role")

    // The decision, and the MDM's limits on top
    let dep = Roles.effective([(.local, .deployer)])
    check(Roles.refusal(.deploy, dep) == nil && Roles.refusal(.rollback, dep) == nil && Roles.refusal(.cancel, dep) == nil, "roles: a deployer deploys, rolls back and cancels")
    check(Roles.refusal(.deploy, mdmViewer)?.contains("MDM") == true, "roles: a refusal names the role and its source")
    check(Roles.refusal(.cancel, Roles.effective([(.local, .viewer)])) != nil, "roles: an observer does not cancel")
    check(Roles.refusal(.rollback, dep, managed: ManagedConfig.read(["allowRollbackFromPhone": false])) != nil, "roles: the MDM may still refuse a rollback")
    check(Roles.refusal(.deploy, dep, managed: ManagedConfig.read(["blockedProjects": ["shop"]]), project: "shop") != nil, "roles: the MDM's blocked projects hold")
    // B127, B128
    check(Roles.bulkLimit(managed: 5, team: 3) == 3 && Roles.bulkLimit(managed: nil, team: nil) == nil, "roles: the lower bulk limit")
    check(Roles.refusal(.bulkDeploy, dep, bulk: 4, teamMaxBulk: 3) != nil && Roles.refusal(.bulkDeploy, dep, bulk: 3, teamMaxBulk: 3) == nil, "roles: a bulk deploy over the team's limit is refused")
    check(Roles.refusal(.bulkDeploy, dep, managed: ManagedConfig.read(["maxBulkDeploy": 2]), bulk: 3) != nil, "roles: the MDM's bulk limit holds")
    // B140, B141
    let picks = [Roles.Pick(key: "V/1", name: "shop", production: true), Roles.Pick(key: "V/2", name: "docs", production: false), Roles.Pick(key: "V/3", name: "api", production: true)]
    let sel = Roles.selectable(picks, Roles.effective([(.local, .developer)]))
    check(sel.ok.map(\.key) == ["V/2"] && sel.skipped.count == 2, "roles: a selection keeps what the role may deploy")
    let sel2 = Roles.selectable(picks, dep) { $0.name == "api" ? "frozen" : nil }
    check(sel2.ok.count == 2 && sel2.skipped.first?.1 == "frozen", "roles: a team rule leaves a project out, with its reason")
    check(Roles.skippedText(0) == nil && Roles.skippedText(2) != nil, "roles: the count of those left out")
    // B99, B110, B111, B137, B138, B118
    check(Roles.noteActions(["open", "redeploy", "rollback"], Roles.effective([(.local, .viewer)])) == ["open"], "roles: an observer's notification keeps no deploy action")
    check(Roles.noteActions(["open", "redeploy"], dep) == ["open", "redeploy"], "roles: a deployer keeps them")
    check(Roles.diagnosis(mdmViewer) == "role: viewer (mdm)", "roles: the diagnosis names the role's code only")
    check(Roles.auditDetail(from: dep, to: mdmViewer) == "role deployer → viewer (mdm)" && Roles.auditDetail(from: dep, to: dep) == nil, "roles: a change goes into the audit log")
    check(AuditLog.Event(rawValue: "role.changed") == .roleChanged && AuditLog.Event.breakGlass.result == "forced", "roles: the audit log's events")
    check(Roles.header(mdmViewer).contains(Roles.Role.viewer.name) && Roles.spoken(mdmViewer, locked: "x").hasSuffix("x"), "roles: the header and VoiceOver")
    check(Roles.needsConfirmation(from: .viewer, to: .deployer) && !Roles.needsConfirmation(from: .deployer, to: .viewer), "roles: raising needs Face ID, lowering does not")
    check(!Roles.notAccessControl.isEmpty, "roles: the honest note")
    // B159
    var snap = DeploySnapshot(at: now, demo: false, waitingProjects: 0, waitingCommits: 0, waitingPRs: 0, building: 0, failed: 0, saving: nil, projects: [])
    check(snap.widgetMayDeploy, "roles: no role in the snapshot, the widget as before")
    snap.role = "viewer"
    check(!snap.widgetMayDeploy && (try? JSONDecoder().decode(DeploySnapshot.self, from: JSONEncoder().encode(snap)))?.role == "viewer", "roles: the widget shows a lock for an observer")

    // B133, B134, B135
    check(BreakGlass.problem("test") != nil && BreakGlass.problem("test test test") != nil && BreakGlass.problem("aaaaaaaaaaaa") != nil, "break glass: no placeholder reasons")
    check(BreakGlass.problem("checkout down, fix for the payment timeout") == nil, "break glass: a real reason")
    check(!BreakGlass.allowed(usedToday: 0, perDay: nil) && !BreakGlass.allowed(usedToday: 0, perDay: 0) && BreakGlass.allowed(usedToday: 0, perDay: 1) && !BreakGlass.allowed(usedToday: 1, perDay: 1), "break glass: per day from the team file, never when not set")
    let utc = TimeZone(identifier: "UTC")!
    check(BreakGlass.usedToday([now, now.addingTimeInterval(-86_400)], now: now, zone: utc) == 1, "break glass: today's count")
    check(BreakGlass.canOverride(["freeze"]) && BreakGlass.canOverride(["window", "phone.hours"]) && !BreakGlass.canOverride(["observer"]) && !BreakGlass.canOverride(["approvals.missing"]) && !BreakGlass.canOverride([]), "break glass: steps over a freeze or a window only")
    let t = BreakGlass.ticket(project: "shop", platform: "Vercel", commit: "abcdef1234567890", reason: "checkout down", by: "dev-one", at: now, rules: ["freeze"])
    check(t.contains("shop (Vercel)") && t.contains("abcdef123456") && !t.contains("abcdef1234567") && t.contains("dev-one") && t.contains("freeze"), "break glass: the ticket text")

    // B113, B114
    let salt: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
    let stored = AdminPin.stored("4711", salt: salt)
    check(!stored.contains("4711") && stored.hasPrefix("0102030405060708:") && AdminPin.matches("4711", stored: stored) && !AdminPin.matches("4712", stored: stored), "admin pin: a salted hash, never the PIN")
    check(AdminPin.stored("4711", salt: [9, 9]) != stored && !AdminPin.matches("4711", stored: "zz:00"), "admin pin: the salt counts, bad entries fail")
    check(AdminPin.valid("1234") && !AdminPin.valid("123") && !AdminPin.valid("12a4") && !AdminPin.valid("123456789"), "admin pin: 4 to 8 digits")
    var tries = AdminPin.Tries(), clock = now
    for _ in 0..<5 { tries = AdminPin.check("0000", stored: stored, tries: tries, now: clock).tries }
    check(tries.locked(now: clock) == 60, "admin pin: five wrong tries lock for a minute")
    check(AdminPin.check("4711", stored: stored, tries: tries, now: clock).ok == false, "admin pin: even the right PIN waits while locked")
    clock = clock.addingTimeInterval(61)
    for _ in 0..<5 { tries = AdminPin.check("0000", stored: stored, tries: tries, now: clock).tries }
    check(tries.locked(now: clock) == 300, "admin pin: the next lock waits longer")
    clock = clock.addingTimeInterval(301)
    let ok = AdminPin.check("4711", stored: stored, tries: tries, now: clock)
    check(ok.ok && ok.tries == AdminPin.Tries(), "admin pin: the right PIN clears the tries")

    // B145, B146
    let env = EnvProtection.environment(["name": "production", "protection_rules": [
        ["type": "required_reviewers", "prevent_self_review": true, "reviewers": [["type": "User", "reviewer": ["login": "lead-one"]], ["type": "Team", "reviewer": ["slug": "ops"]]]],
        ["type": "wait_timer", "wait_timer": 10]], "deployment_branch_policy": ["protected_branches": true, "custom_branch_policies": false]])
    check(env?.reviewers == ["lead-one", "team ops"] && env?.waitMinutes == 10 && env?.preventSelfReview == true, "env: required reviewers and wait timer")
    check(env.map(EnvProtection.text)?.contains("lead-one") == true && EnvProtection.text(EnvProtection.Environment(name: "preview")).contains("preview"), "env: the text")
    check(EnvProtection.waitingForReview(statuses: [["state": "waiting"], ["state": "queued"]]) && !EnvProtection.waitingForReview(statuses: []), "env: a deployment waiting for a review")
    // B148, B149
    check(EnvProtection.vercel(["ssoProtection": ["deploymentType": "preview"], "passwordProtection": NSNull()]) == .sso, "vercel protection: SSO")
    check(EnvProtection.vercel(["ssoProtection": NSNull(), "passwordProtection": NSNull()]) == .open && EnvProtection.vercel(["name": "x"]) == .unknown, "vercel protection: open, or not sent")
    check(EnvProtection.previewRisk(.open, privateRepo: true) != nil && EnvProtection.previewRisk(.sso, privateRepo: true) == nil && EnvProtection.previewRisk(.open, privateRepo: false) == nil, "vercel protection: a public preview of private code is a risk")
    check(EnvProtection.previewText(.unknown) == nil && EnvProtection.previewText(.password) != nil, "vercel protection: texts")
    // B153, B154, B155
    check(EnvProtection.requiredReviews(["required_pull_request_reviews": ["required_approving_review_count": 2]]) == 2 && EnvProtection.requiredReviews([:]) == nil, "branch: required reviews")
    check(EnvProtection.fileTrusted(branch: "main", defaultBranch: "main", reviews: 1) && !EnvProtection.fileTrusted(branch: "feature", defaultBranch: "main", reviews: 2)
          && !EnvProtection.fileTrusted(branch: "main", defaultBranch: "main", reviews: 0), "branch: the team file is trusted from a reviewed default branch only")
    check(EnvProtection.trustText(branch: "main", defaultBranch: "main", reviews: 1) == nil && EnvProtection.trustText(branch: "x", defaultBranch: "main", reviews: 1) != nil, "branch: the trust text")
    let commits: [[String: Any]] = [["author": ["login": "dev-two"], "commit": ["committer": ["date": ISO8601DateFormatter().string(from: now.addingTimeInterval(-7200)), "name": "Dev Two"]]]]
    check(EnvProtection.recentChange(commits, now: now)?.contains("dev-two") == true && EnvProtection.recentChange(commits, now: now.addingTimeInterval(86_400)) == nil, "branch: a change of the team file within a day")

    // B92
    let cache = TeamFileCache(data: Data("{}".utf8), etag: "\"abc\"", readAt: now, source: "acme/shop@main")
    check(cache.state(now: now.addingTimeInterval(60)) == .fresh && cache.state(now: now.addingTimeInterval(3600)) == .stale && cache.state(now: now.addingTimeInterval(8 * 86_400)) == .expired, "team cache: fresh, stale, expired")
    check(cache.state(now: now.addingTimeInterval(-60)) == .expired && cache.note(now: now) == nil && cache.note(now: now.addingTimeInterval(3600)) != nil, "team cache: a clock set back is no proof")

    // B157, B158, B151, B93: the team file
    check(TeamRules.parse(Data(#"{"approvals": 1, "future": {"x": 1}, "projects": {"shop": {"approvals": 2}}}"#.utf8)).problems.isEmpty, "team file: unknown fields stay valid")
    let wrong = TeamRules.parse(Data(#"{"approvals": "two", "projects": {"shop": {"iphone": {"maxBulk": "3"}}}}"#.utf8))
    check(wrong.problems.contains { $0.hasPrefix("approvals:") } && wrong.problems.contains { $0.hasPrefix("projects.shop.iphone.maxBulk:") }, "team file: wrong types are named with their field")
    let d = TeamRules.decide(.deploy(production: true), project: "shop", rules: TeamRules.rules(for: "shop", in: wrong), login: "dev-one", approvals: .found([]), now: now)
    check(!d.allowed && d.codes == ["file"], "team file: a wrong type refuses (fail closed)")
    let ph = TeamRules.rules(for: "shop", in: TeamRules.parse(Data(#"{"iphone": {"maxBulk": 5, "biometricsOnly": true, "breakGlassPerDay": 1}, "projects": {"shop": {"iphone": {"maxBulk": 2}}}}"#.utf8)))
    check(ph.phoneMaxBulk == 2 && ph.phoneBiometricsOnly && ph.phoneBreakGlassPerDay == 1 && ph.phoneRollback, "team file: the iphone fields, a project's replace the file's")

    // B108, B109
    let p = PhoneProject(provider: .vercel, id: "prj_1", name: "shop")
    check(ListSearch("owner:team-web").matches(p, pinned: false, masked: false, owner: "team-web") && !ListSearch("owner:team-web").matches(p, pinned: false, masked: false, owner: "team-api"), "search: owner:")
    check(!ListSearch("owner:team-web").matches(p, pinned: false, masked: false), "search: no owner known, owner: finds nothing")
    check(!ListSearch("-owner:team-web").matches(p, pinned: false, masked: false, owner: "team-web") && ListSearch("-owner:team-web").matches(p, pinned: false, masked: false), "search: -owner:")
    check(ListSearch("owner:me").mine && ListSearch("besitzer:ich").mine && ListSearch("owner:me").matches(p, pinned: false, masked: false, owner: "Team-Web", me: ["dev-one", "team-web"])
          && !ListSearch("owner:me").matches(p, pinned: false, masked: false, owner: "team-api", me: ["dev-one"]), "search: my projects")
    check(!ListSearch("owner:me").isEmpty && ListSearch.suggestions(for: "own").contains("owner:"), "search: owner terms count and are suggested")
    let snapP = try? JSONDecoder().decode(DeploySnapshot.Project.self, from: Data(#"{"name":"shop","platform":"Vercel","status":"waiting","commits":1,"prs":0,"owner":"team-web"}"#.utf8))
    check(snapP?.owner == "team-web", "snapshot: a project names its owner (B107)")

    do {
        let none = ManagedConfig.read(nil), strict = ManagedConfig.read(["organizationName": "Acme IT", "allowMacRemote": false])
        // The Mac remote (RemoteLog.swift): off by the MDM, else a deploy, rollback or free command as a direct one
        let verb = { (n: String) in RemoteVerb.named(n)! }
        let all = Roles.effective([]), looker = Roles.effective([(.local, .viewer)]), oncall = Roles.effective([(.local, .emergency)])
        check(Roles.remoteRefusal(verb("status"), all, managed: strict)?.contains("Acme IT") == true && Roles.remoteRefusal(verb("status"), looker, managed: none) == nil,
              "managed: the Mac remote off stops every command; a viewer still looks")
        check(["deploy", "rollback", "shell.run"].allSatisfy { Roles.remoteRefusal(verb($0), project: "shop", looker, managed: none) != nil && Roles.remoteRefusal(verb($0), project: "shop", all, managed: none) == nil }
              && Roles.remoteRefusal(verb("rollback"), project: "shop", oncall, managed: none) == nil && Roles.remoteRefusal(verb("deploy"), project: "shop", oncall, managed: none) != nil,
              "remote: the role holds a deploy, a rollback and a free command")
        check(Roles.remoteRefusal(verb("deploy"), project: "vercel:billing", all, managed: ManagedConfig.read(["blockedProjects": ["billing"]])) != nil
              && Roles.remoteRefusal(verb("deploy"), project: "shop", all, managed: ManagedConfig.read(["freezeCalendar": ["2000-01-01/2999-01-01"]])) != nil,
              "remote: a blocked project and a freeze of the MDM")
        let two = [PhoneProject(provider: .vercel, id: "prj_1", name: "billing"), PhoneProject(provider: .render, id: "srv-2", name: "billing")]
        check(Roles.remoteProjects("prj_1", in: two).map(\.id) == ["prj_1"] && Roles.remoteProjects("render:Billing", in: two).map(\.id) == ["srv-2"]
              && Roles.remoteProjects("billing", in: two).count == 2 && Roles.remoteProjects("shop", in: two).isEmpty && Roles.remoteProjects(nil, in: two).isEmpty,
              "remote: an id or a host before the name is the listed project")
    }
}

func runRolesTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("identity/cases.json")
    guard let data = try? Data(contentsOf: url), let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let file = top["file"], let fileData = try? JSONSerialization.data(withJSONObject: file),
          let cases = top["cases"] as? [[String: Any]] else { check(false, "roles: the fixture could not be read"); return }
    let d = Roles.parse(fileData)
    check(d.problems.isEmpty && d.identities.count == 2 && d.roles.count == 3, "roles: the fixture's file reads without problems \(d.problems)")
    check(d.requireSignedCommits && d.allowedWebhookHosts == ["hooks.example.com"] && d.breakGlassTeams == ["@acme/oncall"], "roles: the other keys")
    // docs/roles.json, three folders above the fixtures, is the table the CLI reads: the app's matrix says the same.
    let shared = URL(fileURLWithPath: fixtures).appendingPathComponent("../../../docs/roles.json").standardized
    let rows = (try? Data(contentsOf: shared)).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }?["actions"] as? [[String: Any]] ?? []
    check(rows.map { $0["action"] as? String ?? "" } == Roles.matrix.map(\.action), "roles: docs/roles.json lists the matrix's actions")
    check(rows.allSatisfy { r in [Roles.Role.viewer, .deployer, .admin].allSatisfy { Roles.allowed(r["action"] as? String ?? "", $0) == r[$0.rawValue] as? Bool } },
          "roles: docs/roles.json allows what the matrix allows")
    for c in cases {
        let login = c["login"] as? String ?? ""
        let teams = Set((c["teams"] as? [String]) ?? [])
        let e = Roles.effective(login: login, teams: teams, in: d, mdm: nil)
        check(e.role.rawValue == c["role"] as? String && e.rule == c["source"] as? String,
              "roles: \(login) is \(e.role.rawValue) from \(e.rule ?? "-"), as the fixture says")
        check(Roles.phoneAllowed(login, in: d) == (c["phone"] as? Bool), "roles: \(login) phone \(c["phone"] ?? "")")
        check(Roles.mayBreakGlass(role: e.role, teams: teams, in: d) == (c["breakGlass"] as? Bool), "roles: \(login) break glass \(c["breakGlass"] ?? "")")
    }
    for (vercel, github) in (top["vercel"] as? [String: Any]) ?? [:] {
        check(Roles.github(forVercel: vercel, in: d) == github as? String, "roles: Vercel \(vercel) is GitHub \(github as? String ?? "nobody")")
    }
    check(Roles.shown("dev-one", in: d) == "Dev One" && Roles.shown("dev-two", in: d) == "dev-two", "roles: displayName or the login")

    // Fail closed, MDM cap, no roles map
    let unknownTeams = Roles.effective(login: "dev-one", teams: nil, in: d, mdm: nil)
    check(unknownTeams.role == .viewer && unknownTeams.note?.contains("read:org") == true, "roles: teams unreadable is viewer with the reason")
    check(Roles.effective(login: "dev-two", teams: nil, in: d, mdm: nil).role == .admin, "roles: a login's own role counts without teams")
    let capped = Roles.effective(login: "dev-two", teams: [], in: d, mdm: .deployer)
    check(capped.role == .deployer && capped.rule == "MDM", "roles: the MDM caps from above")
    check(Roles.effective(login: "stranger", teams: [], in: d, mdm: .admin).role == .viewer, "roles: the MDM never raises")
    check(Roles.effective(login: "x", teams: nil, in: Roles.Directory(), mdm: nil).role == .deployer, "roles: no roles map, a deployer as before")
    check(Roles.effective(login: nil, teams: nil, in: d, mdm: nil).role == .viewer, "roles: no login known is a viewer")
    check(Roles.text(Roles.Effective(allowed: Roles.allowed(.deployer), role: .deployer, source: nil, rule: "@acme/release", note: nil)) == "Deployer (@acme/release)", "roles: the text with the source")

    // Team cache (591), GitHub teams
    let now = Date(timeIntervalSince1970: 1_798_000_000)
    let tc = Roles.TeamCache(login: "Dev-One", teams: ["@acme/all"], fetched: now.addingTimeInterval(-3000))
    check(tc.valid(for: "dev-one", now: now) && !tc.valid(for: "dev-two", now: now) && !tc.valid(for: "dev-one", now: now.addingTimeInterval(700)),
          "roles: the teams are kept an hour, per login")
    check(Roles.teams(fromGitHub: [["slug": "release", "organization": ["login": "Acme"]], ["slug": "x"]]) == ["@acme/release"], "roles: /user/teams to @org/slug")

    // Wrong values
    let bad = Roles.parse(Data(#"{"roles":{"@acme/x":"owner","not a login":"viewer"},"phoneUsers":"dev-one","breakGlassTeams":["acme"],"identities":{"dev-one":{"mail":"x"}},"requireSignedCommits":"yes","allowedWebhookHosts":["https://x.example.com/p"]}"#.utf8))
    check(bad.problems.count == 7 && bad.roles.isEmpty && bad.phoneUsers == nil, "roles: each wrong value is named (\(bad.problems))")
    check(Roles.parse(Data("[]".utf8)).problems == ["not a JSON object"], "roles: not an object")

    // Matrix (644)
    check(Roles.allowed("Deploy to production", .deployer) && !Roles.allowed("Deploy to production", .viewer)
          && Roles.allowed("See projects, builds and logs", .viewer) && !Roles.allowed("Change the team file", .deployer)
          && !Roles.allowed("unknown", .admin), "roles: the matrix")
    check(Roles.matrix.allSatisfy { $0.admin || !$0.deployer }, "roles: an admin may all a deployer may")

    // Accounts (581–584, 627, 633, 634)
    check(AccountIdentity.report([.init(host: "GitHub", ok: true, text: "Signed in as dev-one")], role: "Deployer")
          == "Role on this iPhone: Deployer\n\nGitHub\nSigned in as dev-one", "accounts: who am I where as text")
    check(AccountIdentity.domain(ofEmail: " Dev@example.TEST ") == "example.test" && AccountIdentity.domain(ofEmail: "nope") == nil
          && AccountIdentity.domain(ofEmail: "a@b@example.com") == nil && AccountIdentity.domain(ofEmail: "x@localhost") == nil, "accounts: only the domain")
    check(AccountIdentity.domainAllowed("firma.example", allowed: ["firma.example"]) && AccountIdentity.domainAllowed("eu.firma.example", allowed: ["Firma.example"])
          && !AccountIdentity.domainAllowed("privat.example", allowed: ["firma.example"]) && !AccountIdentity.domainAllowed("notfirma.example", allowed: ["firma.example"])
          && AccountIdentity.domainAllowed(nil, allowed: nil) && !AccountIdentity.domainAllowed(nil, allowed: ["firma.example"]), "accounts: user@firma.example allowed, user@privat.example refused")
    let a = AccountIdentity.Account(host: "Vercel", login: "dev-one", emailDomain: "privat.example", team: "acme")
    check(AccountIdentity.text(a) == "Signed in as dev-one (privat.example, team acme)", "accounts: signed in as")
    check(AccountIdentity.domainProblem(a, allowed: ["firma.example"])?.contains("not a company account") == true
          && AccountIdentity.domainProblem(a, allowed: nil) == nil, "accounts: the warning for a private account")
    let m = ManagedConfig.read(["allowedEmailDomains": ["Firma.example"]])
    check(m.allowedEmailDomains == ["firma.example"] && m.problems.isEmpty, "managed: allowedEmailDomains")
    check(ManagedConfig.read(["allowedEmailDomains": ["not a domain"]]).problems.count == 1, "managed: a wrong domain is named")
    var b = a; b.login = "dev-two"
    check(AccountIdentity.changed(previous: a, now: b)?.contains("before it was dev-one") == true && AccountIdentity.changed(previous: a, now: a) == nil
          && AccountIdentity.changed(previous: nil, now: a) == nil, "accounts: another login than last time")
    check(AccountIdentity.accessLost(status: 403, rateLimited: false, lastSuccess: now, host: "Render") != nil
          && AccountIdentity.accessLost(status: 403, rateLimited: true, lastSuccess: now, host: "Render") == nil
          && AccountIdentity.accessLost(status: 401, rateLimited: false, lastSuccess: nil, host: "Render") == nil, "accounts: access lost only after success")
    check(AccountIdentity.cacheKeysToClear(host: "Render", keys: ["render:api", "vercel:web", "Render:db"]) == ["render:api", "Render:db"], "accounts: the account's cache only")

    // Provider answers (597–602, 611–613, 615, 621–624)
    let g = ProviderAccess.groupsByProject(groups: [["accessGroupId": "ag_1", "name": "Release"], ["accessGroupId": "ag_2", "name": "All"]],
                                         projects: ["ag_1": [["projectId": "prj_a"]], "ag_2": [["projectId": "prj_a"], ["projectId": "prj_b"]]])
    check(g["prj_a"] == ["All", "Release"] && g["prj_b"] == ["All"], "access groups: per project")
    let counts = ProviderAccess.countByRole([["role": "OWNER", "username": "a"], ["role": "OWNER"], ["role": "MEMBER"], ["role": "VIEWER"], ["role": "OWNER"], ["role": "OWNER"]])
    check(ProviderAccess.countText(counts) == "4 owner, 1 member, 1 viewer" && ProviderAccess.tooManyOwners(counts) != nil
          && ProviderAccess.tooManyOwners(["OWNER": 3]) == nil, "members: counts, no names, too many owners")
    let keys = ProviderAccess.deployKeys([["created_at": "2025-01-01T00:00:00Z", "read_only": true, "title": "build-box"],
                                        ["created_at": "2026-12-01T00:00:00Z", "read_only": false]], now: now)
    check(keys.count == 2 && keys[0].ageDays > 365 && ProviderAccess.deployKeyHint(keys)?.contains("1 older than a year, 1 can write") == true, "deploy keys: age and write")
    let hosts = ProviderAccess.webhookHosts([["config": ["url": "https://hooks.example.com/x?secret=y"]], ["config": ["url": "https://collector.example.net/in"]], ["config": [String: Any]()]])
    check(hosts == ["hooks.example.com", "collector.example.net"], "webhooks: host names only")
    check(ProviderAccess.foreignHosts(hosts + ["a.hooks.example.com"], allowed: d.allowedWebhookHosts) == ["collector.example.net"]
          && ProviderAccess.foreignHosts(hosts, allowed: nil).isEmpty, "webhooks: hosts not on the list")
    let apps = ProviderAccess.appCounts(["installations": [["repository_selection": "all"], ["repository_selection": "selected"]]])
    check(apps.all == 2 && apps.everyRepo == 1, "apps: in all, and those with every repo")
    let commits: [[String: Any]] = [["commit": ["verification": ["verified": true]], "author": ["login": "dev-one"]],
                                    ["commit": ["verification": ["verified": false]], "author": ["login": "outsider"]],
                                    ["commit": [String: Any](), "author": ["login": "dependabot[bot]"]]]
    check(ProviderAccess.unsignedCount(commits) == 2, "commits: unsigned counted")
    check(ProviderAccess.signedRefusal(require: true, unsigned: 2, project: "shop")?.contains("2 commit(s)") == true
          && ProviderAccess.signedRefusal(require: false, unsigned: 2, project: "shop") == nil && ProviderAccess.signedRefusal(require: true, unsigned: 0, project: "shop") == nil,
          "commits: requireSignedCommits holds the deploy")
    check(ProviderAccess.outsideAuthors(commits, members: ["Dev-One"]) == 1 && ProviderAccess.outsideAuthors(commits, members: nil) == nil, "commits: authors outside the organization, bots left out")
}
