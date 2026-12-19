// Checks of identities, roles and access (IDEEN-74 H): ios/App/Roles.swift, AccountIdentity.swift, ProviderAccess.swift and
// allowedEmailDomains of ManagedConfig.swift, against ios/Tests/fixtures/identity/cases.json (the same file
// tests/x/identity.sh gives `deploys identity`). Made-up logins only. Called from main.swift; ios/Tests/team-rules.sh
// runs them alone (also on Linux).

import Foundation

func runRolesTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("identity/cases.json")
    guard let data = try? Data(contentsOf: url), let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let file = top["file"], let fileData = try? JSONSerialization.data(withJSONObject: file),
          let cases = top["cases"] as? [[String: Any]] else { check(false, "roles: the fixture could not be read"); return }
    let d = Roles.parse(fileData)
    check(d.problems.isEmpty && d.identities.count == 2 && d.roles.count == 3, "roles: the fixture's file reads without problems \(d.problems)")
    check(d.requireSignedCommits && d.allowedWebhookHosts == ["hooks.example.com"] && d.breakGlassTeams == ["@acme/oncall"], "roles: the other keys")
    for c in cases {
        let login = c["login"] as? String ?? ""
        let teams = Set((c["teams"] as? [String]) ?? [])
        let e = Roles.effective(login: login, teams: teams, in: d, mdm: nil)
        check(e.role.rawValue == c["role"] as? String && e.source == c["source"] as? String,
              "roles: \(login) is \(e.role.rawValue) from \(e.source ?? "-"), as the fixture says")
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
    check(capped.role == .deployer && capped.source == "MDM", "roles: the MDM caps from above")
    check(Roles.effective(login: "stranger", teams: [], in: d, mdm: .admin).role == .viewer, "roles: the MDM never raises")
    check(Roles.effective(login: "x", teams: nil, in: Roles.Directory(), mdm: nil).role == .deployer, "roles: no roles map, a deployer as before")
    check(Roles.effective(login: nil, teams: nil, in: d, mdm: nil).role == .viewer, "roles: no login known is a viewer")
    check(Roles.text(Roles.Effective(role: .deployer, source: "@acme/release", note: nil)) == "Deployer (@acme/release)", "roles: the text with the source")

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
