// Deploy Center for iPhone — roles on the phone (ideas 74 B): one place decides whether this iPhone may deploy, roll back,
// cancel, promote or export. The role comes from up to four places (the MDM, deploy-center.json, a role per project and
// the local setting) and the strictest wins: each may only take rights away. This is no access control: the key can do
// what its role at the host allows (ProviderRole.swift); the role here stops slips and keeps people who only look from
// touching anything. Pure: ios/Tests checks it, and check-role-gates.py checks that every write in PhoneStore asks it first.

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
}
