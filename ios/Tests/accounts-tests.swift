// Checks of several accounts and teams (ideas 74 A): Accounts.swift, AccountScope.swift, ProviderRole.swift,
// HostRule.swift, Wipe.swift, WorkHours.swift, AccountLock, the snapshot's account and the link's Vercel teams.
// Called from main.swift.

import Foundation

final class AccountKeychain: KeychainBackend {
    var items: [String: Data] = [:]
    var failWrites = false
    func copy(_ key: String, group: String?) -> (status: OSStatus, data: Data?) { items[key].map { (errSecSuccess, $0) } ?? (errSecItemNotFound, nil) }
    func write(_ key: String, _ value: Data, group: String?) -> OSStatus { if failWrites { return errSecParam }; items[key] = value; return errSecSuccess }
    func delete(_ key: String, group: String?) -> OSStatus { items.removeValue(forKey: key) == nil ? errSecItemNotFound : errSecSuccess }
}

func runAccountsTests() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let demo = DemoAccounts.accounts(now: now)

    // A2, A80, A50: limits
    check(Accounts.problems(demo).isEmpty, "accounts: the demo list is valid")
    let many = (0..<21).map { Account(provider: "vercel", id: "id\($0)", label: "L\($0)") }
    check(Accounts.problems(many).contains { $0.contains("20") }, "accounts: more than 20 is refused")
    check(Accounts.problems(Array(many.prefix(20))).isEmpty, "accounts: 20 is fine")
    check(!Accounts.problems([Account(provider: "vercel", id: "a", label: "  ")]).isEmpty, "accounts: an empty label is refused")
    let twins = [Account(provider: "vercel", id: "a", label: "North"), Account(provider: "render", id: "b", label: "north ")]
    check(Accounts.problems(twins).count == 1 && Accounts.problems(twins)[0].contains("north"), "accounts: two accounts with one label are named")
    check(!Accounts.problems([Account(provider: "vercel", id: "a", label: "A"), Account(provider: "vercel", id: "a", label: "B")]).isEmpty, "accounts: ids are unique")
    check(!Accounts.problems([Account(provider: "heroku", id: "a", label: "A")]).isEmpty, "accounts: unknown providers are refused")
    check(Accounts.problems([Account(provider: "netlify", id: "a", label: "A")]).isEmpty && Accounts.readOnly(Account(provider: "fly", id: "b", label: "B")), "accounts: netlify and fly are known, read-only (A74)")
    var n: UInt8 = 0
    let id = Accounts.newID { n &+= 7; return n }
    check(id.count == 8 && id.allSatisfy { $0.isLowercase || $0.isNumber }, "accounts: a new id is 8 letters and digits")
    let round = try? JSONDecoder().decode([Account].self, from: JSONEncoder().encode(demo))
    check(round == demo, "accounts: the list round-trips as JSON")

    // A3: the first app's key moves to the account's name, without loss
    let kc = AccountKeychain(), a = demo[0]
    kc.items["vercel"] = Data("tok".utf8)
    check(Accounts.migrateLegacyKey(to: a, backend: kc, group: nil) == "moved" && kc.items["vercel.demoa001"] == Data("tok".utf8) && kc.items["vercel"] == nil,
          "accounts: the old key moves to vercel.<id>")
    check(Accounts.migrateLegacyKey(to: a, backend: kc, group: nil) == "kept", "accounts: a second run keeps the moved key")
    let kc2 = AccountKeychain(); kc2.items["vercel"] = Data("tok".utf8); kc2.failWrites = true
    check(Accounts.migrateLegacyKey(to: a, backend: kc2, group: nil) == "failed" && kc2.items["vercel"] != nil, "accounts: a failed write keeps the old key")
    check(Accounts.migrateLegacyKey(to: a, backend: AccountKeychain(), group: nil) == "none", "accounts: no old key, nothing to move")

    // A13: removing deletes only that account's things
    let r = Accounts.removal(demo[0], projectKeys: ["Vercel/prj_demoNorthShop"], historyKeys: ["Vercel/prj_demoNorthShop", "Vercel/prj_demoSouthShop"])
    check(r.keys == ["vercel.demoa001"] && r.history == ["Vercel/prj_demoNorthShop"] && r.defaults.allSatisfy { $0.contains("demoa001") },
          "accounts: removing an account deletes its key and cache only")

    // A15, A49, A71: what leaves the phone
    let ex = Accounts.exportable(demo)
    check(ex.count == 2 && !ex.contains { $0["label"] == "Client South" }, "accounts: a company account is not exported")
    check(ex.allSatisfy { Set($0.keys).isSubset(of: ["provider", "label", "team", "color"]) }, "accounts: the export holds labels, never keys")
    var ids = ["n1", "n2", "n3"]
    let imp = Accounts.imported(ex + [["provider": "vercel", "label": "Client North"], ["provider": "evil", "label": "X"], ["provider": "render", "label": "New", "color": "red"]],
                                into: [demo[0]], newID: { ids.removeFirst() })
    check(imp.map(\.label) == ["Own", "New"] && imp.allSatisfy(\.paused) && imp[1].color == nil, "accounts: an import adds paused labels, no duplicates, no bad colours")

    // A77, A78, A38: texts without keys
    let inv = Accounts.inventory(demo, now: now)
    check(inv.contains("vercel\tClient North\tMEMBER\t20\t") && inv.split(separator: "\n").count == 4, "accounts: the inventory names label, role and key age")
    check(!Accounts.inventory(demo, now: now, masked: true).contains("Client"), "accounts: the masked inventory hides labels")
    let who = Accounts.whoAmI(demo, masked: true)
    check(who.contains("demo-dev") && !who.contains("team_demo") && !who.contains("Client"), "accounts: who am I where, masked")
    check(Accounts.shown(demo[2], in: demo, masked: true).hasSuffix("3"), "accounts: masked labels are numbered")

    // A16, A63, A64
    let dup = [Account(provider: "vercel", id: "a", label: "A", login: "dev"), Account(provider: "vercel", id: "b", label: "B", login: "DEV"),
               Account(provider: "vercel", id: "c", label: "C", team: "t", login: "dev")]
    check(Accounts.duplicates(dup).map { $0.map(\.id) } == [["a", "b"]], "accounts: two keys of one login are named")
    check(Accounts.stale(demo, now: now).map(\.id) == ["democ003"], "accounts: unused for 60 days")
    check(Accounts.lastUsedText(demo[0], now: now).contains("today") || Accounts.lastUsedText(demo[0], now: now).contains("heute"), "accounts: used today")
    check(Accounts.staleNote(demo[2]).contains("60"), "accounts: the stale note names the days")

    // A26, A27, A28
    check(Accounts.notePrefix("Client North", accounts: 2) == "Client North: " && Accounts.notePrefix("Client North", accounts: 1) == "", "accounts: notifications name the account when there are several")
    check(Accounts.inFocus(demo, focusIDs: ["demob002"]).map(\.id) == ["demob002"] && Accounts.inFocus(demo, focusIDs: nil).count == 3, "accounts: a Focus shows its accounts")
    let g = Accounts.grouped([("demob002", "shop waits"), (nil, "x"), ("demoa001", "shop builds")], order: demo)
    check(g.hasPrefix("Client North:\n• shop builds") && g.contains("Client South:\n• shop waits") && g.hasSuffix("• x"), "accounts: the morning summary is grouped")

    // A44: colours
    check(Accounts.palette.allSatisfy(Accounts.readable), "accounts: the palette reads in light and dark mode")
    check(!Accounts.readable("#FFFF00") && !Accounts.readable("#000000") && !Accounts.readable("nope"), "accounts: yellow and black do not")

    // A41, A59, A47
    check(Accounts.healthLine(demo[2], limit: KeyHealth.Limit(remaining: 5, limit: 100, resetAt: nil, seen: now), lastError: "HTTP 403", now: now) == "Own · " + KeyHealth.ageText(days: 100) + " · " + L("limit low", "Limit knapp") + " · HTTP 403", "accounts: the health line names the key age")
    check(Accounts.diagnosis(demo) == "Accounts: render 1, vercel 2" || Accounts.diagnosis(demo) == "Konten: render 1, vercel 2", "accounts: the diagnosis counts, never names")
    let s = Accounts.schedule(demo, active: "demob002", remaining: ["demoa001": 50, "democ003": 900], parallel: 2)
    check(s == [["demob002", "democ003"], ["demoa001"]], "accounts: the active account is read first, then by remaining limit")
    check(Accounts.schedule(demo, active: nil, remaining: ["demoa001": 0], parallel: 5).flatMap { $0 } == ["demob002", "democ003"], "accounts: an exhausted limit waits")

    // A43: two "shop" projects in two teams; pinning one pins only that one
    let shops = DemoAccounts.projects().map(\.project).filter { $0.name == "shop" }
    let suite = UserDefaults(suiteName: "accounts-tests")!
    suite.removePersistentDomain(forName: "accounts-tests")
    Pins.toggle(shops[0].key, suite)
    check(shops.count == 2 && Pins.all(suite).contains(shops[0].key) && !Pins.all(suite).contains(shops[1].key), "accounts: two teams' shop, only one pinned")

    // A11, A52, A53
    check(AccountScope.missingOrgs(repos: ["acme/shop", "Acme/api", "me/blog", "other/x"], login: "me", orgs: ["tools"]) == ["acme", "other"], "scope: the missing organizations")
    check(AccountScope.missingText([]) == nil && AccountScope.missingText(["acme"])!.contains("acme"), "scope: a text when one is missing")
    check(AccountScope.vercel(status: 403, code: "sso_required") == .sso && AccountScope.vercel(status: 403, code: "team_unauthorized") == .team
          && AccountScope.vercel(status: 403, code: "forbidden") == .role && AccountScope.vercel(status: 401, code: nil) == .key, "scope: Vercel's codes")
    check(AccountScope.render(status: 403, message: nil, otherWorkspacesAnswer: true) == .workspace && AccountScope.render(status: 403, message: nil, otherWorkspacesAnswer: false) == .role
          && AccountScope.render(status: 403, message: "service suspended", otherWorkspacesAnswer: true) == .suspended && AccountScope.render(status: 401, message: nil, otherWorkspacesAnswer: true) == .key,
          "scope: Render's 401 and 403 per workspace (B150 too)")
    check(AccountScope.text(.sso, provider: "Vercel", account: "Client North").contains("Client North"), "scope: the text names the account")

    // A34, B121
    check(ProviderRole.vercelMayDeploy("MEMBER") && !ProviderRole.vercelMayDeploy("VIEWER") && !ProviderRole.vercelMayDeploy("BILLING") && ProviderRole.vercelMayDeploy(nil), "role: Vercel roles that deploy")
    check(!ProviderRole.vercelMayDeploy("DEVELOPER", production: true) && ProviderRole.vercelMayDeploy("DEVELOPER"), "role: a Vercel developer deploys previews only")
    check(ProviderRole.renderMayDeploy("Developer") && !ProviderRole.renderMayDeploy("viewer"), "role: Render roles")
    check(ProviderRole.githubMayPush(["pull": true, "push": true]) && !ProviderRole.githubMayPush(["pull": true]), "role: GitHub push")
    check(ProviderRole.excessHint(appRole: "viewer", provider: "vercel", providerRole: "MEMBER") != nil
          && ProviderRole.excessHint(appRole: "deployer", provider: "vercel", providerRole: "MEMBER") == nil
          && ProviderRole.excessHint(appRole: "deployer", provider: "vercel", providerRole: "OWNER") != nil
          && ProviderRole.excessHint(appRole: "viewer", provider: "vercel", providerRole: "VIEWER") == nil, "role: a key with more rights than the role")

    // A67
    func host(_ s: String) -> HostRule.HostError? { if case .failure(let e) = HostRule.validate(s) { return e }; return nil }
    check(host("https://git.example.com") == nil && host("https://git.example.com:443/api/v3") == nil, "host: an https DNS name")
    check((try? HostRule.validate("https://GIT.example.com/").get())?.absoluteString == "https://git.example.com/api/v3", "host: the base gets /api/v3")
    check(host("http://git.example.com") == .notHTTPS && host("https://u:p@git.example.com") == .userInfo && host("https://git.example.com:8443") == .port
          && host("https://10.0.0.1") == .ipAddress && host("https://[::1]") == .ipAddress && host("https://localhost") == .notDNS
          && host("https://git.example.com/evil") == .path && host("https://git.example.com/?x=1") == .path && host("nope") == .notURL, "host: what is refused")

    // A61
    let plan = Wipe.plan(accounts: demo, present: ["keySavedAt.vercel.demoa001", "accountCache.demob002", "listSort", "com.apple.configuration.managed"])
    check(plan.keychain.contains("vercel.demob002") && plan.keychain.contains("github") && plan.defaults == ["accountCache.demob002", "keySavedAt.vercel.demoa001", "listSort"],
          "wipe: every key, and the settings that are there")
    check(plan.files.contains(DeploySnapshot.fileName) && Wipe.summary(plan).contains("\(plan.keychain.count)"), "wipe: the MDM's settings stay, the snapshot goes")

    // A58, B116
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    let day = WorkHours()                                   // Mon–Fri 08–18
    check(day.contains(at("2027-01-04T09:00:00Z"), calendar: cal) && !day.contains(at("2027-01-04T18:00:00Z"), calendar: cal) && !day.contains(at("2027-01-09T09:00:00Z"), calendar: cal), "hours: a day span, no weekend")
    let night = WorkHours(from: "22:00", to: "06:00", days: [6])  // Friday night
    check(night.contains(at("2027-01-08T23:00:00Z"), calendar: cal) && night.contains(at("2027-01-09T03:00:00Z"), calendar: cal) && !night.contains(at("2027-01-09T23:00:00Z"), calendar: cal)
          && !night.contains(at("2027-01-08T03:00:00Z"), calendar: cal), "hours: over midnight belongs to the starting day")
    check(night.end(after: at("2027-01-08T23:00:00Z"), calendar: cal) == at("2027-01-09T06:00:00Z") && day.end(after: at("2027-01-09T09:00:00Z"), calendar: cal) == nil, "hours: the end of the shift")
    check(!WorkHours(from: "25:00", to: "06:00").valid && !WorkHours(from: "08:00", to: "08:00").valid && !WorkHours(days: []).valid, "hours: invalid spans")
    check(WorkHours.shiftOver(endsAt: at("2027-01-09T06:00:00Z"), now: at("2027-01-09T06:00:00Z")) && !WorkHours.shiftOver(endsAt: nil, now: now), "hours: signed out at the end of the shift")

    // A32
    let personal = AccountLock.Rule(always: false, graceMinutes: 15), company = AccountLock.company(managedGrace: nil)
    let all = AccountLock.strictest([personal, company, AccountLock.Rule(graceMinutes: 5, biometricsOnly: true)])
    check(all.always && all.graceMinutes == 0 && all.biometricsOnly, "lock: the strictest rule wins under All")
    check(AccountLock.asks(company, since: now, now: now.addingTimeInterval(1)) && !AccountLock.asks(personal, since: now, now: now.addingTimeInterval(60)), "lock: a company account asks every time")
    check(AccountLock.strictest([]) == AccountLock.Rule(), "lock: no accounts, the default rule")

    // A20, A21
    let snapJSON = #"{"name":"shop","platform":"Vercel","status":"waiting","commits":1,"prs":0,"account":"Client North"}"#
    let p = try? JSONDecoder().decode(DeploySnapshot.Project.self, from: Data(snapJSON.utf8))
    check(p?.account == "Client North", "snapshot: a project names its account")
    let old = try? JSONDecoder().decode(DeploySnapshot.Project.self, from: Data(#"{"name":"shop","platform":"Vercel","status":"waiting","commits":1,"prs":0}"#.utf8))
    check(old != nil && old?.account == nil, "snapshot: an old project without an account decodes")
    var lk = LinkedKeys(); lk.vercelTeam = "team_a"; lk.vercelTeams = ["team_b", "team_a", ""]
    check(lk.allVercelTeams == ["team_b", "team_a"], "link: all Vercel teams, each once")
    let oldLink = try? JSONDecoder().decode(LinkedKeys.self, from: JSONEncoder().encode(LinkedKeys()))
    check(oldLink?.vercelTeams == nil && oldLink?.allVercelTeams == [], "link: an old link has no list of teams")

    // Art. 17: the report after "Hand the device back" says what went and what stayed
    let wiped = Wipe.plan(accounts: [], present: ["a", "b", "com.apple.configuration.managed"])
    let report = Wipe.report(wiped, auditKept: true, keysFailed: 1)
    check(report.contains("\(wiped.keychain.count - 1) keychain entries, 2 settings") && report.contains("1 keychain entries could not be deleted")
          && report.contains("audit log stays"), "wipe: the report counts what went and names what stayed")
    check(Wipe.report(wiped, auditKept: false, keysFailed: 0).contains("audit log is deleted"), "wipe: the audit log goes without a lock")

    // A1, A33, A40, A9, A10, A36: what the clients read
    let teams = Vercel.teamInfos(["teams": [["id": "team_n", "name": "North", "membership": ["role": "VIEWER"], "billing": ["plan": "pro"]],
                                            ["id": "team_s", "slug": "south", "membership": ["role": "OWNER"], "billing": ["plan": "hobby"]], ["name": "no id"]]])
    check(teams.map(\.id) == ["team_n", "team_s"] && teams[1].name == "south", "vercel: every team of the token")
    check(!teams[0].mayDeploy && teams[1].mayDeploy && teams[1].hobby && Vercel.hobbyNote("hobby") != nil && Vercel.hobbyNote("pro") == nil, "vercel: role and plan per team")
    check(GitHub.orgLogins([["login": "acme"], ["id": 3], ["login": "tools"]]) == ["acme", "tools"], "github: the token's organizations")
    check(GitHub.mayPush(["permissions": ["pull": true, "push": false]]) == false && GitHub.mayPush(["permissions": ["admin": true]]) == true && GitHub.mayPush(["name": "x"]) == nil, "github: push permission of a repository")
    let owners = Render.ownerList([["owner": ["id": "tea-1", "name": "Company", "type": "team"]], ["owner": ["id": "usr-2", "email": "dev@example.com", "type": "user"]], ["cursor": "x"]])
    check(owners == [Render.Owner(id: "tea-1", name: "Company", type: "team"), Render.Owner(id: "usr-2", name: "usr-2", type: "user")], "render: the workspaces of the key, never an e-mail (1490)")

    // "Who am I where": one row per team, workspace and organization, with the role where the host names one
    let v = WhoAmI.vercel(login: "dev", teams: teams, chosen: "team_s")
    check(v.map(\.account.team) == ["North", "south"] && v.map(\.account.role) == ["VIEWER", "OWNER"] && v.map(\.inUse) == [false, true], "who am i: a row per Vercel team")
    check(WhoAmI.vercel(login: "dev", teams: [], chosen: nil).map(\.account.team) == [nil], "who am i: a Vercel key without a team is the own account")
    check(WhoAmI.render(login: nil, owners: owners).map(\.account.team) == ["Company", "usr-2"], "who am i: a row per Render workspace")
    let g = WhoAmI.github(login: "dev", memberships: [["role": "member", "state": "active", "organization": ["login": "tools"]],
                                                      ["role": "admin", "organization": ["login": "acme"]],
                                                      ["role": "member", "state": "pending", "organization": ["login": "later"]]])
    check(g.map(\.account.team) == [nil, "acme", "tools"] && g.map(\.account.role) == [nil, "admin", "member"] && Set(g.map(\.id)).count == 3,
          "who am i: the own GitHub account and its organizations, no pending invitation")
    check(WhoAmI.text(g, masked: false).contains("dev · acme · admin") && !WhoAmI.text(g, masked: true).contains("acme"), "who am i: the text to share, masked without names")
}
