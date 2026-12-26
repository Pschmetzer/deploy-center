// Deploy Center for iPhone — roles on the phone (ideas 74 B) and roles from the directory (IDEEN-74 H 586–593, 630, 639,
// 642–645). One place decides whether this iPhone may deploy, roll back, cancel, promote or export. The role comes from up
// to four places (the MDM, deploy-center.json, a role per project and the local setting) and the strictest wins: each may
// only take rights away. This is no access control: the key can do what its role at the host allows (ProviderRole.swift);
// the role here stops slips and keeps people who only look from touching anything. Pure: ios/Tests checks it, and
// check-role-gates.py checks that every write in PhoneStore asks it first.
//
// The team file (deploy-center.json) also says who people are, read the way `deploys identity` reads it (lib/x-identity.sh):
//
//   "identities":      {"dev-one": {"vercel": "devone", "renderDomain": "example.com", "displayName": "Dev One"}}
//   "roles":           {"@acme/release": "deployer", "@acme/all": "viewer", "dev-two": "admin"}
//   "phoneUsers":      ["dev-one"]                  only these logins deploy from a phone (others look)
//   "breakGlassTeams": ["@acme/oncall"]             only these teams (or an admin) may force past a rule
//   "requireSignedCommits": true                    a production deploy waits while unsigned commits wait
//   "allowedWebhookHosts": ["hooks.example.com"]    webhooks to other hosts are named in the repo check
//
// A directory role comes from the GitHub teams of the login (kept for an hour), maintained by the company's directory sync
// (SCIM) at GitHub: Deploy Center only reads. The highest role that matches counts; the MDM's `role` caps it from above.
// When the teams cannot be read (a token without read:org), the answer is "viewer" with the reason: fail closed.
// Foundation only, so ios/Tests checks it on any machine.

import Foundation

enum Roles {
    enum Role: String, CaseIterable, Codable {
        /// Looks only.
        case viewer
        /// On call: rolls back and cancels, deploys nothing.
        case emergency
        /// Previews only; production is for the release manager.
        case developer
        /// Production deploys, promote, rollback and cancel; no bulk deploys, no data export.
        case releaseManager
        /// Everything but changing the policy.
        case deployer
        /// Everything.
        case admin

        var name: String {
            switch self {
            case .viewer: return L("Observer", "Beobachter")
            case .emergency: return L("Emergency", "Notfall")
            case .developer: return L("Developer (previews)", "Entwickler (Previews)")
            case .releaseManager: return L("Release manager", "Release-Manager")
            case .deployer: return L("Deployer", "Deployer")
            case .admin: return L("Admin", "Admin")
            }
        }

        /// What the role allows, and who gives more (idea B160).
        var help: String {
            switch self {
            case .viewer: return L("You can look at every project, but not deploy, roll back or cancel. A team admin can give you more.",
                                   "Du siehst alle Projekte, kannst aber nicht deployen, zurückrollen oder abbrechen. Mehr Rechte gibt ein Team-Admin.")
            case .emergency: return L("You can roll back and cancel a build, the way out of a bad deploy, but not deploy.",
                                      "Du kannst zurückrollen und Builds abbrechen, den Weg aus einem schlechten Deploy, aber nicht deployen.")
            case .developer: return L("You can deploy previews and cancel builds. Production deploys are for the release manager.",
                                      "Du kannst Previews deployen und Builds abbrechen. Produktions-Deploys macht der Release-Manager.")
            case .releaseManager: return L("You can deploy to production, promote, roll back and cancel, one project at a time.",
                                           "Du kannst in Produktion deployen, promoten, zurückrollen und abbrechen, ein Projekt nach dem anderen.")
            case .deployer: return L("You can deploy, roll back, cancel and export. Only the policy is not yours to change.",
                                     "Du kannst deployen, zurückrollen, abbrechen und exportieren. Nur die Regeln änderst du nicht.")
            case .admin: return L("You can do everything here, the policy included.", "Du kannst hier alles, auch die Regeln ändern.")
            }
        }
    }

    /// What RoleWatch does with the role last seen (as stored) and the role now. save: note the new one. from: the
    /// old role, when the person is to be told; nil on the first start and when nothing changed.
    static func change(seen: String?, now: Role) -> (save: Bool, from: Role?) {
        let old = seen.flatMap(Role.init(rawValue:))
        return old == now ? (false, nil) : (true, old)
    }

    /// Every action that changes something on a host or takes data off the phone (idea B83).
    enum Action: String, CaseIterable {
        case deploy, preview, rollback, cancel, promote, redeploy, bulkDeploy, exportData, changePolicy
    }

    static func allowed(_ r: Role) -> Set<Action> {
        switch r {
        case .viewer: return []
        case .emergency: return [.rollback, .cancel]
        case .developer: return [.preview, .cancel]
        case .releaseManager: return [.deploy, .preview, .rollback, .cancel, .promote, .redeploy]
        case .deployer: return Set(Action.allCases).subtracting([.changePolicy])
        case .admin: return Set(Action.allCases)
        }
    }

    static func may(_ r: Role, _ a: Action) -> Bool { allowed(r).contains(a) }

    // MARK: Where a role comes from (ideas B95, B96, B97)

    enum Source: String, CaseIterable {
        case mdm, teamFile, project, local
        var name: String {
            switch self {
            case .mdm: return L("set by your organization (MDM)", "von deiner Organisation (MDM)")
            case .teamFile: return L("from deploy-center.json", "aus deploy-center.json")
            case .project: return L("for this project", "für dieses Projekt")
            case .local: return L("set on this iPhone", "auf diesem iPhone eingestellt")
            }
        }
    }

    struct Effective: Equatable {
        /// What may be done: the rights all sources leave.
        var allowed: Set<Action>
        /// The strictest named role, for the header ("Role: Observer · from MDM").
        var role: Role
        var source: Source?
        /// The rule that set the role, by name: "@acme/release", a login, "MDM" (nil: no rule named).
        var rule: String?
        /// Why the role is lower than it could be, for the team file's roles (nil: nothing to say).
        var note: String?
        func may(_ a: Action) -> Bool { allowed.contains(a) }
    }

    static let rank: [Role: Int] = [.viewer: 0, .emergency: 1, .developer: 2, .releaseManager: 3, .deployer: 4, .admin: 5]

    /// The strictest of <roles>: the rights every one of them gives. No role named at all: deployer (the app as before).
    static func effective(_ roles: [(Source, Role)]) -> Effective {
        guard let first = roles.first else { return Effective(allowed: allowed(.deployer), role: .deployer, source: nil) }
        var set = Set(Action.allCases), low = first
        for (s, r) in roles {
            set.formIntersection(allowed(r))
            if rank[r, default: 0] < rank[low.1, default: 0] { low = (s, r) }
        }
        return Effective(allowed: set, role: low.1, source: low.0)
    }

    /// The MDM's role (viewer, deployer, admin) as one of these.
    static func fromManaged(_ r: ManagedConfig.Role?) -> Role? {
        switch r { case .viewer?: return .viewer; case .deployer?: return .deployer; case .admin?: return .admin; case nil: return nil }
    }

    /// The team file's word: an observer is a viewer; nothing said, no limit from it.
    static func fromTeam(observer: Bool) -> Role? { observer ? .viewer : nil }

    /// The role chosen on this iPhone (Settings), nil: none.
    static let localKey = "roleLocal"
    static var local: Role? { UserDefaults.standard.string(forKey: localKey).flatMap(Role.init(rawValue:)) }

    /// The role now: the MDM's, the team file's (an observer), the project's and the local one; the strictest wins, and
    /// of two as strict the one named first (the MDM before the rest).
    static func current(managed: ManagedConfig = .current, local: Role? = Roles.local, teamObserver: Bool = false, project: Role? = nil) -> Effective {
        var list: [(Source, Role)] = []
        if let m = fromManaged(managed.role) { list.append((.mdm, m)) }
        if let t = fromTeam(observer: teamObserver) { list.append((.teamFile, t)) }
        if let p = project { list.append((.project, p)) }
        if let l = local { list.append((.local, l)) }
        return effective(list)
    }

    // MARK: Roles per project (ideas B104, B105)

    /// The role for <platform>:<name> from a map like {"shop-*": "deployer", "vercel:api": "releaseManager", "*": "viewer"},
    /// matched the way `deploys owners` matches (Owners.owner): platform:name, then the name, then the longest prefix.
    /// An unknown role name in the map is the strictest (viewer): a typo must not give rights.
    static func projectRole(platform: String, name: String, map: [String: String]) -> Role? {
        guard let w = Owners.owner(platform: platform, name: name, in: map) else { return nil }
        return Role(rawValue: w) ?? .viewer
    }

    // MARK: The decision

    /// Why <action> is refused under <e> (and the MDM's own limits), or nil when it may go ahead.
    static func refusal(_ a: Action, _ e: Effective, managed: ManagedConfig = ManagedConfig(), project: String? = nil, bulk: Int? = nil,
                        teamMaxBulk: Int? = nil) -> String? {
        if !e.may(a) {
            let from = e.source.map { " (\($0.name))" } ?? ""
            return L("Your role on this iPhone is \(e.role.name)\(from): it does not allow this. \(e.role.help)",
                     "Deine Rolle auf diesem iPhone ist \(e.role.name)\(from): sie erlaubt das nicht. \(e.role.help)")
        }
        let m: ManagedConfig.Action?
        switch a {
        case .deploy, .preview, .promote, .redeploy: m = .deploy
        case .rollback: m = .rollback
        case .bulkDeploy: m = .bulkDeploy(bulk ?? 0)
        case .exportData: m = .exportSettings
        case .cancel, .changePolicy: m = nil
        }
        if let m, let why = managed.refusal(m, project: project) { return why }
        if a == .bulkDeploy, let n = bulk, let max = bulkLimit(managed: managed.maxBulkDeploy, team: teamMaxBulk), n > max {
            return L("At most \(max) projects at once from this iPhone (deploy-center.json).", "Höchstens \(max) Projekte auf einmal von diesem iPhone (deploy-center.json).")
        }
        return nil
    }

    // MARK: Bulk deploys (ideas B127, B128, B140, B141)

    /// The lower of the MDM's and the team file's limit; nil when neither sets one.
    static func bulkLimit(managed: Int?, team: Int?) -> Int? {
        [managed, team].compactMap { $0 }.min()
    }

    struct Pick: Equatable { var key: String; var name: String; var production: Bool }

    /// The projects of a multiple selection that may be deployed, and the others with the reason each is left out.
    /// <teamRefusal> answers for the team rules of one project (freeze, window, phone); nil: allowed.
    static func selectable(_ picks: [Pick], _ e: Effective, teamRefusal: (Pick) -> String? = { _ in nil }) -> (ok: [Pick], skipped: [(Pick, String)]) {
        var ok: [Pick] = [], skipped: [(Pick, String)] = []
        for p in picks {
            let a: Action = p.production ? .deploy : .preview
            if !e.may(a) {
                skipped.append((p, L("your role (\(e.role.name)) does not deploy \(p.production ? "to production" : "previews")",
                                     "deine Rolle (\(e.role.name)) deployt keine \(p.production ? "Produktion" : "Previews")")))
            } else if let why = teamRefusal(p) { skipped.append((p, why)) } else { ok.append(p) }
        }
        return (ok, skipped)
    }

    static func skippedText(_ n: Int) -> String? {
        n == 0 ? nil : L("\(n) without the right to deploy are left out.", "\(n) ohne Deploy-Recht bleiben außen vor.")
    }

    // MARK: Where the role shows (ideas B99, B110, B111, B137, B138)

    /// The actions of a notification this role keeps: "redeploy" and "deploy" go for anyone who may not.
    static func noteActions(_ ids: [String], _ e: Effective) -> [String] {
        ids.filter { id in
            let l = id.lowercased()
            if l.contains("redeploy") { return e.may(.redeploy) }
            if l.contains("rollback") { return e.may(.rollback) }
            if l.contains("deploy") { return e.may(.deploy) }
            return true
        }
    }

    static func header(_ e: Effective) -> String {
        L("Role: \(e.role.name)", "Rolle: \(e.role.name)") + (e.source.map { " · " + $0.name } ?? "")
    }

    /// For VoiceOver: the role and, when a button is locked, why.
    static func spoken(_ e: Effective, locked reason: String?) -> String {
        header(e) + (reason.map { ". " + L("Locked: ", "Gesperrt: ") + $0 } ?? "")
    }

    /// For the diagnosis: the role's code and its source, nothing else.
    static func diagnosis(_ e: Effective) -> String { "role: \(e.role.rawValue)" + (e.source.map { " (\($0.rawValue))" } ?? "") }

    /// The audit log's detail of a change of role.
    static func auditDetail(from old: Effective, to new: Effective) -> String? {
        guard old.role != new.role || old.allowed != new.allowed else { return nil }
        return "role \(old.role.rawValue) → \(new.role.rawValue)" + (new.source.map { " (\($0.rawValue))" } ?? "")
    }

    /// Lowering the role needs nothing; raising it needs Face ID (and the admin PIN when one is set), as on the Mac.
    static func needsConfirmation(from old: Role, to new: Role) -> Bool { rank[new, default: 0] > rank[old, default: 0] }

    /// What this phone's role is, and what it is not (ideas B118).
    static var notAccessControl: String { L("The role here is no access control: the key can do what its role at the host allows. For real limits, give the key a smaller role there.",
                                    "Die Rolle hier ist keine Zugriffskontrolle: der Schlüssel kann, was seine Rolle beim Anbieter erlaubt. Für echte Grenzen dem Schlüssel dort eine kleinere Rolle geben.") }

    /// The roles a team file may name (viewer, deployer, admin); the phone's other roles come from the app's own settings.
    static let teamRoles: Set<Role> = [.viewer, .deployer, .admin]

    struct Identity: Equatable {
        var github: String
        var vercel: String?
        var renderDomain: String?
        var displayName: String?
    }

    /// The people part of a team file.
    struct Directory: Equatable {
        var identities: [String: Identity] = [:]      // by GitHub login, lower case
        var roles: [String: Role] = [:]               // "@org/team" or a login, lower case
        var phoneUsers: [String]?
        var breakGlassTeams: [String] = []
        var requireSignedCommits = false
        var allowedWebhookHosts: [String]?
        var problems: [String] = []
        /// Whether the file says who may change something from a phone.
        var limitsWho: Bool { phoneUsers != nil || !roles.isEmpty }
        var isEmpty: Bool { identities.isEmpty && roles.isEmpty && phoneUsers == nil && breakGlassTeams.isEmpty }
    }

    static func isLogin(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 39 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } && !s.hasPrefix("-")
    }
    /// "@org/team-slug".
    static func isTeam(_ s: String) -> Bool {
        guard s.hasPrefix("@") else { return false }
        let p = s.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        return p.count == 2 && isLogin(String(p[0])) && !p[1].isEmpty && p[1].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    static func parse(_ data: Data) -> Directory {
        var d = Directory()
        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        guard let top = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] else { d.problems.append("not a JSON object"); return d }
        if let v = top["identities"] {
            if let o = v as? [String: Any] {
                for (login, value) in o {
                    guard isLogin(login), let e = value as? [String: Any] else { d.problems.append("identities.\(login): a GitHub login with an object"); continue }
                    let s: (String) -> String? = { k in (e[k] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(80)) } }
                    let extra = e.keys.filter { !["vercel", "renderDomain", "displayName"].contains($0) }
                    if !extra.isEmpty { d.problems.append("identities.\(login): unknown key \(extra.sorted().joined(separator: ", "))") }
                    d.identities[login.lowercased()] = Identity(github: login, vercel: s("vercel"), renderDomain: s("renderDomain")?.lowercased(), displayName: s("displayName"))
                }
            } else { d.problems.append("identities: must be an object") }
        }
        if let v = top["roles"] {
            if let o = v as? [String: Any] {
                for (who, value) in o {
                    guard isTeam(who) || isLogin(who) else { d.problems.append("roles.\(who): an @org/team or a login"); continue }
                    guard let s = value as? String, let r = Role(rawValue: s.lowercased()), teamRoles.contains(r) else { d.problems.append("roles.\(who): viewer, deployer or admin"); continue }
                    d.roles[who.lowercased()] = r
                }
            } else { d.problems.append("roles: must be an object") }
        }
        if let v = top["phoneUsers"] {
            if let a = v as? [Any], a.allSatisfy({ ($0 as? String).map(isLogin) ?? false }) { d.phoneUsers = a.compactMap { ($0 as? String)?.lowercased() } }
            else { d.problems.append("phoneUsers: a list of GitHub logins") }
        }
        if let v = top["breakGlassTeams"] {
            if let a = v as? [Any], a.allSatisfy({ ($0 as? String).map(isTeam) ?? false }) { d.breakGlassTeams = a.compactMap { ($0 as? String)?.lowercased() } }
            else { d.problems.append("breakGlassTeams: a list of @org/team") }
        }
        if let v = top["requireSignedCommits"] {
            if let n = v as? NSNumber, String(cString: n.objCType) == "c" { d.requireSignedCommits = n.boolValue }
            else if !(v is NSNumber), let b = v as? Bool { d.requireSignedCommits = b }
            else { d.problems.append("requireSignedCommits: true or false") }
        }
        if let v = top["allowedWebhookHosts"] {
            if let a = v as? [Any], a.allSatisfy({ ($0 as? String).map { !$0.isEmpty && $0.contains(".") && !$0.contains("/") } ?? false }) {
                d.allowedWebhookHosts = a.compactMap { ($0 as? String)?.lowercased() }
            } else { d.problems.append("allowedWebhookHosts: a list of host names") }
        }
        d.problems.sort()
        return d
    }

    // MARK: Who is who (585, 587, 639)

    /// The GitHub login behind a Vercel user name (as Vercel shows who started a deploy); nil when not listed.
    static func github(forVercel name: String, in d: Directory) -> String? {
        d.identities.values.first { $0.vercel?.lowercased() == name.lowercased() }?.github
    }
    /// The name to show for a login: the team file's displayName, else the login.
    static func shown(_ login: String, in d: Directory) -> String { d.identities[login.lowercased()]?.displayName ?? login }

    // MARK: The role (589–592)

    /// teams: the login's teams as "@org/slug" (nil: could not be read). Without a "roles" map everyone is a deployer,
    /// as before; with one, a login that matches nothing is a viewer.
    static func effective(login: String?, teams: Set<String>?, in d: Directory, mdm: Role?) -> Effective {
        var e: Effective
        if d.roles.isEmpty {
            e = Effective(allowed: allowed(.deployer), role: .deployer, source: nil, rule: nil, note: nil)
        } else if let login {
            var best: (Role, String)?
            if let r = d.roles[login.lowercased()] { best = (r, login) }
            if let teams {
                for t in teams.map({ $0.lowercased() }).sorted() {
                    if let r = d.roles[t], best.map({ rank[r, default: 0] > rank[$0.0, default: 0] }) ?? true { best = (r, t) }
                }
                e = Effective(allowed: allowed(best?.0 ?? .viewer), role: best?.0 ?? .viewer, source: best == nil ? nil : .teamFile, rule: best?.1, note: best == nil ? L("None of your teams has a role in deploy-center.json.", "Keines deiner Teams hat eine Rolle in deploy-center.json.") : nil)
            } else {
                // Teams unknown: a role of the login itself still counts, a team role cannot be checked.
                e = Effective(allowed: allowed(best?.0 ?? .viewer), role: best?.0 ?? .viewer, source: best == nil ? nil : .teamFile, rule: best?.1,
                              note: L("Your GitHub teams could not be read (the token needs read:org), so team roles do not count.",
                                      "Deine GitHub-Teams waren nicht lesbar (das Token braucht read:org), daher zählen Team-Rollen nicht."))
            }
        } else {
            e = Effective(allowed: allowed(.viewer), role: .viewer, source: nil, rule: nil, note: L("This phone does not know its GitHub login: add a GitHub token.", "Dieses iPhone kennt seinen GitHub-Login nicht: GitHub-Token hinzufügen."))
        }
        if let m = mdm, rank[m, default: 0] < rank[e.role, default: 0] { e = Effective(allowed: e.allowed.intersection(allowed(m)), role: m, source: .mdm, rule: "MDM", note: L("Your organization's device management limits this phone.", "Die Geräteverwaltung deiner Organisation begrenzt dieses iPhone.")) }
        return e
    }

    /// The text for "My role" per project: "Deployer (@acme/release)".
    static func text(_ e: Effective) -> String { e.role.name + (e.rule.map { " (\($0))" } ?? "") }

    /// The teams of a login, kept an hour (GitHub /user/teams costs a call per page).
    struct TeamCache: Codable, Equatable {
        var login: String
        var teams: [String]
        var fetched: Date
        static let ttl: TimeInterval = 3600
        func valid(for login: String, now: Date) -> Bool { self.login.lowercased() == login.lowercased() && now.timeIntervalSince(fetched) < Self.ttl && now >= fetched }
        func expires() -> Date { fetched.addingTimeInterval(Self.ttl) }
    }

    /// GitHub's /user/teams answer → "@org/slug".
    static func teams(fromGitHub json: [[String: Any]]) -> [String] {
        json.compactMap { t in
            guard let slug = t["slug"] as? String, let org = (t["organization"] as? [String: Any])?["login"] as? String else { return nil }
            return "@\(org)/\(slug)".lowercased()
        }.sorted()
    }

    // MARK: Phone users and break glass (630, 631, 642)

    /// With "phoneUsers", only those logins may change anything from a phone; everyone else looks.
    static func phoneAllowed(_ login: String?, in d: Directory) -> Bool {
        guard let list = d.phoneUsers else { return true }
        guard let l = login?.lowercased() else { return false }
        return list.contains(l)
    }

    /// Who may go past a rule on purpose (a freeze, missing approvals): an admin, or a member of a break-glass team.
    /// Without "breakGlassTeams" it is as before: whoever may deploy.
    static func mayBreakGlass(role: Role, teams: Set<String>?, in d: Directory) -> Bool {
        if role == .admin { return true }
        guard !d.breakGlassTeams.isEmpty else { return role == .deployer }
        guard let teams else { return false }
        return !Set(teams.map { $0.lowercased() }).isDisjoint(with: d.breakGlassTeams)
    }

    // MARK: The matrix (644, 645: docs/TEAM.md has the same table, scripts/check-roles.py compares)

    static let matrix: [(action: String, viewer: Bool, deployer: Bool, admin: Bool)] = [
        ("See projects, builds and logs", true, true, true),
        ("Deploy a preview", false, true, true),
        ("Deploy to production", false, true, true),
        ("Roll back", false, true, true),
        ("Cancel a build", false, true, true),
        ("Deploy in a freeze or without approvals (break glass)", false, false, true),
        ("Change the team file", false, false, true),
    ]

    static func allowed(_ action: String, _ r: Role) -> Bool {
        guard let row = matrix.first(where: { $0.action == action }) else { return false }
        return r == .admin ? row.admin : r == .deployer ? row.deployer : row.viewer
    }
}

extension Owners {
    /// One line for the screen.
    static func summary(_ w: Who, project: String) -> String {
        guard let o = w.owner else { return L("\(project) has no owner.", "\(project) hat keinen Besitzer.") }
        if let d = w.deputy {
            return L("\(project): \(o), today \(d) stands in\(w.until.map { " until \($0)" } ?? "")",
                     "\(project): \(o), heute vertritt \(d)\(w.until.map { " bis \($0)" } ?? "")")
        }
        return L("\(project): \(o)", "\(project): \(o)")
    }
}
