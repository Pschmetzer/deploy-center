// Checks of roles, observers and rights on the iPhone (ideas 74 B): Roles.swift, BreakGlass.swift, AdminPin.swift,
// EnvProtection.swift, TeamFileCache, the owner search and the snapshot's role. Called from main.swift.

import Foundation

func runRolesTests() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    typealias A = Roles.Action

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
}
