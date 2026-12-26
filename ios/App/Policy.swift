// Deploy Center for iPhone — The policy engine: one place that says whether an action may go ahead, and every reason why
// not. It joins what the device, the company's device management (ManagedConfig), the team file (TeamRules) and the
// approvals say, in one fixed order (docs/POLICY.md):
//
//     device → mdm → role → projects → freeze → window → approval → ticket
//
// Two steps, both pure: `facts(…)` turns the inputs into plain yes/no facts, `combine(_:)` turns the facts into a decision.
// `combine` is the decision table: tests/fixtures/shared/policy-table.json holds its cases, and `deploys policy decide`
// (lib/x-policy.sh) answers the same table with the same codes, so the phone and the Mac cannot drift apart.
//
// Fail closed: a check that could not be made (its stage is in `facts.failed`) refuses, and so does a team file that is
// older than `teamMaxAge` when it came from the Mac. Cancel is never held back by a freeze, a window, approvals, a ticket
// or deploys being switched off: it only stops something. Nothing here starts, stops or asks for anything.

import Foundation

enum Policy {
    /// The order of the checks. Reasons come out in this order, all of them, not only the first.
    static let order = ["device", "mdm", "role", "projects", "freeze", "window", "approval", "ticket"]

    /// Team rules from the Mac's snapshot count only while younger than this (1266); then the phone reads them itself.
    static let teamMaxAge: TimeInterval = 3600

    enum Kind: String, CaseIterable { case deploy, preview, rollback, cancel, bulk }

    /// One reason code: stable (audit log, support, `deploys policy`), with a text and what to do, in English and German.
    struct Code: Equatable {
        var code: String
        var stage: String
        var source: String   // device, mdm, team or app
        var en: String, de: String
        var todoEn: String, todoDe: String
        var text: String { L(en, de) }
        var todo: String { L(todoEn, todoDe) }
    }

    static let codes: [Code] = [
        Code(code: "device.passcode", stage: "device", source: "device", en: "This iPhone has no passcode.", de: "Dieses iPhone hat keinen Code.",
             todoEn: "Set a passcode in Settings › Face ID & Passcode.", todoDe: "In Einstellungen › Face ID & Code einen Code festlegen."),
        Code(code: "device.audit", stage: "device", source: "device", en: "The audit log cannot be written on this iPhone.", de: "Das Audit-Log lässt sich auf diesem iPhone nicht schreiben.",
             todoEn: "Free some storage, then try again; cancelling a build still works.", todoDe: "Etwas Speicher freigeben und erneut versuchen; einen Build abbrechen geht weiterhin."),
        Code(code: "mdm.deploy.off", stage: "mdm", source: "mdm", en: "Your organization does not allow deploys from this iPhone.", de: "Deine Organisation erlaubt keine Deploys von diesem iPhone.",
             todoEn: "Deploy from a Mac, or ask your IT.", todoDe: "Vom Mac deployen oder die IT fragen."),
        Code(code: "mdm.rollback.off", stage: "mdm", source: "mdm", en: "Your organization does not allow rollbacks from this iPhone.", de: "Deine Organisation erlaubt keine Rollbacks von diesem iPhone.",
             todoEn: "Roll back from a Mac, or ask your IT.", todoDe: "Vom Mac zurückrollen oder die IT fragen."),
        Code(code: "mdm.project.blocked", stage: "mdm", source: "mdm", en: "Your organization blocks this project on an iPhone.", de: "Deine Organisation sperrt dieses Projekt auf dem iPhone.",
             todoEn: "Use a Mac for this project.", todoDe: "Für dieses Projekt einen Mac nutzen."),
        Code(code: "mdm.bulk.max", stage: "mdm", source: "mdm", en: "More projects at once than your organization allows.", de: "Mehr Projekte auf einmal, als deine Organisation erlaubt.",
             todoEn: "Pick fewer projects.", todoDe: "Weniger Projekte wählen."),
        Code(code: "role.viewer", stage: "role", source: "mdm", en: "This iPhone is set to look only.", de: "Dieses iPhone ist auf „nur ansehen“ gestellt.",
             todoEn: "Ask your IT for the deployer role.", todoDe: "Die IT um die Rolle „Deployer“ bitten."),
        Code(code: "mac.observer", stage: "role", source: "app", en: "Your Mac is in observer mode.", de: "Dein Mac ist im Beobachter-Modus.",
             todoEn: "Turn it off where it was set (deploys readonly off, DEPLOYS_READONLY or the team observer list), then pull to refresh.", todoDe: "Dort abschalten, wo er gesetzt ist (deploys readonly off, DEPLOYS_READONLY oder die Beobachter des Teams), dann zum Aktualisieren ziehen."),
        Code(code: "role.observer", stage: "role", source: "team", en: "You are an observer in deploy-center.json.", de: "Du bist Beobachter in deploy-center.json.",
             todoEn: "Ask a team admin to take you off the observers.", todoDe: "Einen Team-Admin bitten, dich von den Beobachtern zu nehmen."),
        Code(code: "login.unknown", stage: "role", source: "team", en: "The team lists observers, and this iPhone does not know your GitHub login.", de: "Das Team nennt Beobachter, und dieses iPhone kennt deinen GitHub-Login nicht.",
             todoEn: "Add a GitHub token.", todoDe: "Einen GitHub-Token hinzufügen."),
        Code(code: "role.team", stage: "role", source: "team", en: "deploy-center.json does not let your GitHub login do this from the iPhone (roles, phoneUsers).", de: "deploy-center.json erlaubt deinem GitHub-Login das nicht vom iPhone (roles, phoneUsers).",
             todoEn: "Add a GitHub token, or ask a team admin for a role.", todoDe: "Einen GitHub-Token hinzufügen oder einen Team-Admin um eine Rolle bitten."),
        Code(code: "team.file", stage: "projects", source: "team", en: "deploy-center.json has errors.", de: "deploy-center.json hat Fehler.",
             todoEn: "Fix the file (deploys team validate).", todoDe: "Die Datei reparieren (deploys team validate)."),
        Code(code: "team.stale", stage: "projects", source: "team", en: "The team rules from the Mac are older than an hour.", de: "Die Teamregeln vom Mac sind älter als eine Stunde.",
             todoEn: "Pull to refresh, so the phone reads them itself.", todoDe: "Zum Aktualisieren ziehen, damit das iPhone sie selbst liest."),
        Code(code: "phone.off", stage: "projects", source: "team", en: "deploy-center.json does not allow production deploys from the iPhone.", de: "deploy-center.json erlaubt keine Produktions-Deploys vom iPhone.",
             todoEn: "Deploy from a Mac.", todoDe: "Vom Mac deployen."),
        Code(code: "commit.unsigned", stage: "projects", source: "team", en: "GitHub does not show this commit as verified (requireSignedCommits).", de: "GitHub zeigt diesen Commit nicht als verifiziert (requireSignedCommits).",
             todoEn: "Sign the commit and push it again.", todoDe: "Den Commit signieren und neu pushen."),
        Code(code: "rollback.plan", stage: "projects", source: "team", en: "No successful production deploy in the history to roll back to (requireRollbackPlan).", de: "Kein erfolgreicher Produktions-Deploy im Verlauf, auf den man zurückrollen kann (requireRollbackPlan).",
             todoEn: "Deploy from a Mac with --force and a reason.", todoDe: "Vom Mac mit --force und Begründung deployen."),
        Code(code: "rollback.off", stage: "projects", source: "team", en: "deploy-center.json does not allow rollbacks from the iPhone (rollbackPolicy, iphone.allowRollback).", de: "deploy-center.json erlaubt keine Rollbacks vom iPhone (rollbackPolicy, iphone.allowRollback).",
             todoEn: "Roll back from a Mac.", todoDe: "Vom Mac zurückrollen."),
        Code(code: "bulk.max", stage: "projects", source: "team", en: "More projects at once than the team allows (bulkPolicy).", de: "Mehr Projekte auf einmal, als das Team erlaubt (bulkPolicy).",
             todoEn: "Pick fewer projects.", todoDe: "Weniger Projekte wählen."),
        Code(code: "freeze.active", stage: "freeze", source: "team", en: "Deploys are frozen.", de: "Deploys sind eingefroren.",
             todoEn: "Wait until the freeze ends, or ask a team admin.", todoDe: "Bis zum Ende des Freeze warten oder einen Team-Admin fragen."),
        Code(code: "window.closed", stage: "window", source: "team", en: "Outside the shared deploy window.", de: "Außerhalb des gemeinsamen Deploy-Fensters.",
             todoEn: "Wait for the window, or ask for an exception.", todoDe: "Auf das Fenster warten oder um eine Ausnahme bitten."),
        Code(code: "hours.outside", stage: "window", source: "team", en: "Outside the hours for deploys from the iPhone.", de: "Außerhalb der Zeiten für Deploys vom iPhone.",
             todoEn: "Wait for the hours, or deploy from a Mac.", todoDe: "Auf die Zeiten warten oder vom Mac deployen."),
        Code(code: "approval.unreadable", stage: "approval", source: "team", en: "The approvals could not be checked.", de: "Die Freigaben ließen sich nicht prüfen.",
             todoEn: "Check the connection and the GitHub token, then try again.", todoDe: "Verbindung und GitHub-Token prüfen, dann erneut versuchen."),
        Code(code: "approval.blocked", stage: "approval", source: "team", en: "Changes were requested.", de: "Es wurden Änderungen angefordert.",
             todoEn: "Resolve the review first.", todoDe: "Erst das Review klären."),
        Code(code: "approval.missing", stage: "approval", source: "team", en: "Not enough approvals.", de: "Zu wenige Freigaben.",
             todoEn: "Ask a teammate to approve.", todoDe: "Jemanden im Team um Freigabe bitten."),
        Code(code: "approval.groups", stage: "approval", source: "team", en: "The approvals do not come from enough groups.", de: "Die Freigaben kommen nicht aus genug Gruppen.",
             todoEn: "Ask someone from another group of approverGroups to approve.", todoDe: "Jemanden aus einer anderen Gruppe von approverGroups um Freigabe bitten."),
        Code(code: "ticket.missing", stage: "ticket", source: "team", en: "No ticket named in the change.", de: "Keine Ticketnummer in der Änderung.",
             todoEn: "Name the ticket (like OPS-123) in the commit or pull request.", todoDe: "Das Ticket (z. B. OPS-123) im Commit oder Pull Request nennen."),
        Code(code: "check.failed", stage: "", source: "app", en: "A check could not be made, so nothing goes ahead.", de: "Eine Prüfung ließ sich nicht durchführen, deshalb geht nichts weiter.",
             todoEn: "Try again; if it stays, send the diagnostics to your admin.", todoDe: "Erneut versuchen; bleibt es, die Diagnose an den Admin schicken."),
    ]

    static func code(_ c: String) -> Code? { codes.first { $0.code == c } }

    /// Rules an exception may lift (a freeze and approvals cannot be excepted: that is what break-glass on the Mac is for).
    static let exceptable = ["window", "hours", "ticket"]

    // MARK: Facts

    /// The plain facts one decision rests on. Every field has the value that changes nothing.
    struct Facts: Equatable {
        var kind: Kind = .deploy
        var count = 1
        var passcode: Bool?            // nil: not known (counts as set)
        /// The audit log could not be written (IDEEN-74 1239): fail closed, as a deploy without its record cannot be shown
        /// later. Device management cannot lift it: a managed value only tightens. Cancelling stays possible.
        var auditUnwritable = false
        var mdmViewer = false, mdmDeployOff = false, mdmRollbackOff = false, mdmBlocked = false
        var mdmBulkMax: Int?
        var observer = false, loginUnknown = false
        /// The Mac's phone feed says it is in observer mode: it decides whether this iPhone changes anything.
        var macObserver = false
        var teamRoleDenied = false, commitUnverified = false
        var fileProblems = false, teamStale = false, phoneOff = false
        var rollbackAllowed = true
        var noRollbackTarget = false
        var bulkMax: Int?
        var freeze = false
        var windowOpen = true, hoursOpen = true, previewWindow = false
        var need = 0, previewNeed = 0, rollbackNeed = 0, bulkNeed = 0
        var have = 0
        /// approvalsFromGroups: approvals from this many different groups of approverGroups (production deploys), and how
        /// many groups the approvals that count cover.
        var groupsNeed = 0, groupsHave = 0
        var approvalsUnreadable = false, approvalsBlocked = false
        var ticketRequired = false, ticketPresent = false
        /// Rules lifted by an exception that is valid now (window, hours, ticket).
        var excepted: [String] = []
        /// Stages whose check could not be made.
        var failed: [String] = []
    }

    struct Reason: Equatable {
        var code: String
        var stage: String
        var source: String
        var text: String { Policy.code(code)?.text ?? code }
        var todo: String { Policy.code(code)?.todo ?? "" }
    }

    struct Decision: Equatable {
        var allowed: Bool { reasons.isEmpty }
        var reasons: [Reason] = []
        var codes: [String] { reasons.map(\.code) }
        /// Where the first reason comes from (device, mdm, team, app); nil when allowed.
        var source: String? { reasons.first?.source }
        /// The hash of the facts (policy version, 1162).
        var version = ""
    }

    // MARK: The decision table

    static func combine(_ f: Facts) -> Decision {
        var d = Decision()
        func add(_ c: String) {
            guard !d.reasons.contains(where: { $0.code == c }), let k = code(c) else { return }
            d.reasons.append(Reason(code: c, stage: k.stage, source: k.source))
        }
        let k = f.kind
        let ships = k == .deploy || k == .bulk          // production
        let changes = k != .cancel
        for stage in order {
            if f.failed.contains(stage) { add("check.failed"); continue }
            switch stage {
            case "device":
                if f.passcode == false { add("device.passcode") }
                if f.auditUnwritable, changes { add("device.audit") }
            case "mdm":
                if f.mdmDeployOff, k == .deploy || k == .bulk || k == .preview { add("mdm.deploy.off") }
                if f.mdmRollbackOff, k == .rollback { add("mdm.rollback.off") }
                if f.mdmBlocked, changes { add("mdm.project.blocked") }
                if k == .bulk, let m = f.mdmBulkMax, f.count > m { add("mdm.bulk.max") }
            case "role":
                if f.mdmViewer { add("role.viewer") }
                if f.macObserver { add("mac.observer") }
                if f.observer { add("role.observer") } else if f.loginUnknown { add("login.unknown") }
                if f.teamRoleDenied { add("role.team") }
            case "projects":
                if ships || k == .rollback {
                    if f.fileProblems { add("team.file") }
                    if f.teamStale { add("team.stale") }
                }
                if ships, f.phoneOff { add("phone.off") }
                if ships, f.commitUnverified { add("commit.unsigned") }
                if ships, f.noRollbackTarget { add("rollback.plan") }
                if k == .rollback, !f.rollbackAllowed { add("rollback.off") }
                if k == .bulk, let m = f.bulkMax, f.count > m { add("bulk.max") }
            case "freeze":
                if ships, f.freeze { add("freeze.active") }
            case "window":
                if (ships || (k == .preview && f.previewWindow)), !f.windowOpen, !f.excepted.contains("window") { add("window.closed") }
                if ships, !f.hoursOpen, !f.excepted.contains("hours") { add("hours.outside") }
            case "approval":
                let need: Int
                switch k {
                case .deploy: need = max(f.need, f.groupsNeed)
                case .bulk: need = max(f.need, f.bulkNeed, f.groupsNeed)
                case .preview: need = f.previewNeed
                case .rollback: need = f.rollbackNeed
                case .cancel: need = 0
                }
                guard need > 0 else { break }
                if f.approvalsUnreadable { add("approval.unreadable") }
                else if f.approvalsBlocked { add("approval.blocked") }
                else if f.have < need { add("approval.missing") }
                else if ships, f.groupsHave < f.groupsNeed { add("approval.groups") }
            case "ticket":
                if ships, f.ticketRequired, !f.ticketPresent, !f.excepted.contains("ticket") { add("ticket.missing") }
            default: break
            }
        }
        d.version = version(f)
        return d
    }

    // MARK: From the inputs to the facts

    /// The parts of deploy-center.json that only the policy reads: exceptions, previewPolicy, rollbackPolicy, bulkPolicy,
    /// requireTicket (the project's entry replaces the top one).
    struct Extras: Equatable {
        var exceptions: [Exception] = []
        var previewApprovals = 0, previewWindow = false
        var rollbackAllow = true, rollbackApprovals = 0
        var bulkMax: Int?, bulkApprovals = 0
        var requireTicket = false
        /// "roles", "phoneUsers" and "requireSignedCommits" (Roles.swift).
        var directory = Roles.Directory()
        var problems: [String] = []
    }

    struct Exception: Equatable {
        var project: String
        var rule: String
        var until: String
        var reason: String
    }

    /// Reads the policy parts of a team file. Problems make the team file count as broken (fail closed).
    static func extras(_ data: Data, project: String? = nil) -> Extras {
        var e = Extras()
        guard let top = (try? JSONSerialization.jsonObject(with: data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data)) as? [String: Any] else { return e }
        e.directory = Roles.parse(data)
        // A wrong value here would let more people through, so it counts like any broken part.
        e.problems += e.directory.problems.filter { p in ["roles", "phoneUsers", "requireSignedCommits"].contains { p.hasPrefix($0) } }
        let entry = project.flatMap { (top["projects"] as? [String: Any])?[$0] as? [String: Any] }
        func obj(_ k: String) -> [String: Any]? {
            if let v = entry?[k] { if let o = v as? [String: Any] { return o }; e.problems.append("projects.\(project ?? "").\(k): must be an object"); return nil }
            guard let v = top[k] else { return nil }
            if let o = v as? [String: Any] { return o }
            e.problems.append("\(k): must be an object"); return nil
        }
        func int(_ o: [String: Any], _ k: String, _ at: String, _ r: ClosedRange<Int>) -> Int? {
            guard let v = o[k] else { return nil }
            // JSONSerialization gives NSNumber; a Bool is an NSNumber too and must not read as 0 or 1 (as TeamRules.int).
            if let n = v as? NSNumber, String(cString: n.objCType) != "c", n.doubleValue == n.doubleValue.rounded(), r.contains(n.intValue) { return n.intValue }
            e.problems.append("\(at).\(k): must be a whole number from \(r.lowerBound) to \(r.upperBound)"); return nil
        }
        func bool(_ o: [String: Any], _ k: String, _ at: String) -> Bool? {
            guard let v = o[k] else { return nil }
            if let n = v as? NSNumber, String(cString: n.objCType) == "c" { return n.boolValue }
            e.problems.append("\(at).\(k): true or false"); return nil
        }
        if let p = obj("previewPolicy") {
            e.previewApprovals = int(p, "approvals", "previewPolicy", 0...10) ?? 0
            e.previewWindow = bool(p, "window", "previewPolicy") ?? false
        }
        if let r = obj("rollbackPolicy") {
            e.rollbackAllow = bool(r, "allow", "rollbackPolicy") ?? true
            e.rollbackApprovals = int(r, "approvals", "rollbackPolicy", 0...10) ?? 0
        }
        if let b = obj("bulkPolicy") {
            e.bulkMax = int(b, "max", "bulkPolicy", 1...500)
            e.bulkApprovals = int(b, "approvals", "bulkPolicy", 0...10) ?? 0
        }
        if let v = entry?["requireTicket"] ?? top["requireTicket"] {
            if let n = v as? NSNumber, String(cString: n.objCType) == "c" { e.requireTicket = n.boolValue } else { e.problems.append("requireTicket: true or false") }
        }
        if let list = top["exceptions"] {
            if let items = list as? [Any] {
                for (i, item) in items.enumerated() {
                    guard let o = item as? [String: Any], let p = o["project"] as? String, !p.isEmpty,
                          let r = o["rule"] as? String, let u = o["until"] as? String else {
                        e.problems.append("exceptions[\(i)]: needs project, rule, until and reason"); continue
                    }
                    let why = (o["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if why.isEmpty { e.problems.append("exceptions[\(i)]: an exception without a reason does not count"); continue }
                    if !exceptable.contains(r) { e.problems.append("exceptions[\(i)].rule: \(r) cannot be excepted (only \(exceptable.joined(separator: ", ")))"); continue }
                    if TeamRules.end(of: u) == nil { e.problems.append("exceptions[\(i)].until: must be YYYY-MM-DD or an ISO time"); continue }
                    e.exceptions.append(Exception(project: p, rule: r, until: u, reason: why))
                }
            } else { e.problems.append("exceptions: must be a list") }
        }
        return e
    }

    /// The rules lifted for <project> at <now>: an exception counts until its day ends (UTC), or to the second.
    static func excepted(_ list: [Exception], project: String, now: Date) -> [String] {
        list.filter { ($0.project == project || $0.project == "*") && now < (TeamRules.end(of: $0.until) ?? .distantPast) }.map(\.rule)
    }

    /// Exceptions that end within <days> (a reminder 7 days before, 1182). Already ended ones are not listed.
    static func expiring(_ list: [Exception], now: Date, days: Int = 7) -> [Exception] {
        list.filter { e in
            guard let end = TeamRules.end(of: e.until) else { return false }
            return end > now && end <= now.addingTimeInterval(Double(days) * 86_400)
        }
    }

    /// A ticket like OPS-123 or #123 in a commit message or pull request title.
    /// Words that look like a ticket key and are none (UTF-8, ISO-8601, SHA-256 …).
    static var notTickets: Set<String> { Ticket.notTickets }   // ios/App/ChangeRecord.swift

    static func hasTicket(_ text: String) -> Bool {
        let text = Ticket.withoutPRNumber(text)
        if text.range(of: #"#[0-9]+\b"#, options: .regularExpression) != nil { return true }
        let re = try? NSRegularExpression(pattern: #"\b([A-Z][A-Z0-9]{1,9})-[0-9]+\b"#)
        let ns = text as NSString
        return re?.matches(in: text, range: NSRange(location: 0, length: ns.length)).contains { !notTickets.contains(ns.substring(with: $0.range(at: 1))) } ?? false
    }

    /// Everything one decision needs. teamAt: when the team rules were read (nil: read just now by the phone).
    struct Context {
        var managed = ManagedConfig()
        var rules: TeamRules.Rules?
        var extras = Extras()
        var teamAt: Date?
        var login: String?
        var approvals: TeamRules.ApprovalAnswer?
        var changesRequested: [TeamRules.Approval] = []
        var passcode: Bool?
        /// The last audit-log write failed (AuditLog), so changes wait until it works again.
        var auditUnwritable = false
        var ticketText = ""
        var count = 1
        var now = Date()
        var local = TimeZone.current
        var failed: [String] = []
        /// The Mac's freeze from the snapshot (`deploys freeze`), so the phone keeps it too (IDEEN-74 E 421).
        var macFreezeUntil: Date?
        /// The Mac is in observer mode (the phone feed's `readonly`).
        var macObserver = false
        /// Rules of deploy-center.json only a Mac checks (TeamPolicy.macOnly): with any, the iPhone does not deploy.
        var macOnly: [String] = []
        /// The newest successful production deploy in the history (requireRollbackPlan); nil: none, or not readable.
        var lastLive: Date?
        /// The login's teams as "@org/slug"; nil: not readable.
        var teams: Set<String>?
        /// The members of the teams in "observers" and "approverGroups"; a missing team was not readable.
        var teamMembers: TeamRules.Members = [:]
        /// GitHub's word on the commit's signature (requireSignedCommits); nil: not readable.
        var verified: Bool?
    }

    static func facts(_ kind: Kind, project: String, _ c: Context) -> Facts {
        var f = Facts()
        f.kind = kind; f.count = c.count; f.passcode = c.passcode; f.auditUnwritable = c.auditUnwritable; f.failed = c.failed
        f.macObserver = c.macObserver
        let m = c.managed
        f.mdmViewer = m.role == .viewer
        f.mdmDeployOff = m.allowDeployFromPhone == false
        f.mdmRollbackOff = m.allowRollbackFromPhone == false
        f.mdmBlocked = m.blocked(project) || m.readOnly(project)
        f.mdmBulkMax = m.maxBulkDeploy
        // IDEEN-74 E: deploy targets, the MDM's work hours and freeze calendar and the Mac's freeze, as the existing codes.
        if kind == .preview ? !m.targetAllowed("preview") : (kind == .deploy || kind == .bulk) && !m.targetAllowed("production") { f.mdmDeployOff = true }
        if let w = m.workHours, !TeamRules.windowOpen([w], now: c.now, local: c.local) { f.hoursOpen = false }
        let frozen = Freeze.timeline(mdm: m.freezeCalendar ?? [], team: [], macUntil: c.macFreezeUntil, now: c.now)
        if Freeze.active(frozen.spans, now: c.now) != nil { f.freeze = true }
        if let r = c.rules {
            if let login = c.login { f.observer = TeamRules.isObserver(login, r.observers, now: c.now, members: c.teamMembers) }
            else { f.loginUnknown = !r.observers.isEmpty }
            f.fileProblems = !r.problems.isEmpty || !c.extras.problems.isEmpty
            f.phoneOff = !r.phoneDeploy || !c.macOnly.isEmpty
            if kind == .deploy || kind == .bulk { f.noRollbackTarget = TeamRules.rollbackMissing(r, lastLive: c.lastLive, now: c.now) != nil }
            if TeamRules.activeFreeze(r.freeze, now: c.now) != nil { f.freeze = true }
            if let w = r.window, !w.isEmpty { f.windowOpen = TeamRules.windowOpen(w, now: c.now, local: c.local) }
            if let h = r.phoneHours, !h.isEmpty, !TeamRules.windowOpen(h, now: c.now, local: c.local) { f.hoursOpen = false }
            // As the CLI (team_gate): approvalsByDay and iphone.approvals raise it, and each group of approvalsFromGroups
            // needs one approval, so it needs at least that many.
            f.need = m.approvals(team: max(TeamRules.approvalsNeeded(r, now: c.now, onPhone: true), r.approvalsFromGroups))
            f.groupsNeed = r.approvalsFromGroups
            switch c.approvals {
            case nil, .unreadable?: f.approvalsUnreadable = true
            case .found(let all)?:
                let have = TeamRules.expire(all, validHours: r.approvalsValidHours, now: c.now).have
                f.have = have.count
                if r.approvalsFromGroups > 0 { f.groupsHave = TeamRules.groupsCovered(have, groups: r.approverGroups, members: c.teamMembers).count }
                f.approvalsBlocked = r.blockOnChangesRequested && !c.changesRequested.isEmpty
            }
        }
        if let at = c.teamAt, c.now.timeIntervalSince(at) > teamMaxAge { f.teamStale = true }
        let x = c.extras
        f.previewNeed = x.previewApprovals; f.previewWindow = x.previewWindow
        f.rollbackAllowed = x.rollbackAllow && c.rules?.phoneRollback != false   // "iphone": allowRollback
        f.rollbackNeed = x.rollbackApprovals
        f.bulkMax = x.bulkMax; f.bulkNeed = x.bulkApprovals
        f.ticketRequired = x.requireTicket; f.ticketPresent = hasTicket(c.ticketText)
        f.excepted = excepted(x.exceptions, project: project, now: c.now)
        // "phoneUsers" and "roles": without them both say yes. The MDM's role has its own codes.
        let action: Roles.Action = kind == .bulk ? .bulkDeploy : kind == .preview ? .preview : kind == .rollback ? .rollback : kind == .cancel ? .cancel : .deploy
        f.teamRoleDenied = !Roles.phoneAllowed(c.login, in: x.directory)
            || !Roles.effective(login: c.login, teams: c.teams, in: x.directory, mdm: nil).may(action)
        if kind == .deploy || kind == .bulk { f.commitUnverified = x.directory.requireSignedCommits && c.verified != true }
        return f
    }

    /// The decision for <kind> on <project>: `facts`, then `combine`.
    static func decide(_ kind: Kind, project: String, _ c: Context) -> Decision { combine(facts(kind, project: project, c)) }

    // MARK: Version, audit, text

    /// The facts as a JSON object, in the form of tests/fixtures/shared/policy-table.json (only what differs from the default).
    static func json(_ f: Facts) -> [String: Any] {
        let d = Facts()
        var o: [String: Any] = ["kind": f.kind.rawValue]
        if f.count != d.count { o["count"] = f.count }
        if let p = f.passcode { o["passcode"] = p }
        let flags: [(String, Bool, Bool)] = [
            ("auditUnwritable", f.auditUnwritable, false), ("mdmViewer", f.mdmViewer, false), ("mdmDeployOff", f.mdmDeployOff, false), ("mdmRollbackOff", f.mdmRollbackOff, false),
            ("mdmBlocked", f.mdmBlocked, false), ("observer", f.observer, false), ("macObserver", f.macObserver, false), ("loginUnknown", f.loginUnknown, false),
            ("teamRoleDenied", f.teamRoleDenied, false), ("commitUnverified", f.commitUnverified, false),
            ("fileProblems", f.fileProblems, false), ("teamStale", f.teamStale, false), ("phoneOff", f.phoneOff, false),
            ("rollbackAllowed", f.rollbackAllowed, true), ("noRollbackTarget", f.noRollbackTarget, false), ("freeze", f.freeze, false), ("windowOpen", f.windowOpen, true),
            ("hoursOpen", f.hoursOpen, true), ("previewWindow", f.previewWindow, false), ("approvalsUnreadable", f.approvalsUnreadable, false),
            ("approvalsBlocked", f.approvalsBlocked, false), ("ticketRequired", f.ticketRequired, false), ("ticketPresent", f.ticketPresent, false)]
        for (k, v, def) in flags where v != def { o[k] = v }
        let nums: [(String, Int)] = [("need", f.need), ("previewNeed", f.previewNeed), ("rollbackNeed", f.rollbackNeed), ("bulkNeed", f.bulkNeed), ("have", f.have),
                                     ("groupsNeed", f.groupsNeed), ("groupsHave", f.groupsHave)]
        for (k, v) in nums where v != 0 { o[k] = v }
        if let m = f.mdmBulkMax { o["mdmBulkMax"] = m }
        if let m = f.bulkMax { o["bulkMax"] = m }
        if !f.excepted.isEmpty { o["excepted"] = f.excepted }
        if !f.failed.isEmpty { o["failed"] = f.failed }
        return o
    }

    /// Facts from a JSON object (the decision table, `deploys policy decide`). Unknown keys are refused (nil).
    static func facts(json o: [String: Any]) -> Facts? {
        var f = Facts()
        let known: Set<String> = ["kind", "count", "passcode", "auditUnwritable", "mdmViewer", "mdmDeployOff", "mdmRollbackOff", "mdmBlocked", "mdmBulkMax",
                                  "observer", "macObserver", "loginUnknown", "teamRoleDenied", "commitUnverified", "fileProblems", "teamStale", "phoneOff", "rollbackAllowed", "noRollbackTarget", "bulkMax", "freeze",
                                  "windowOpen", "hoursOpen", "previewWindow", "need", "previewNeed", "rollbackNeed", "bulkNeed", "have", "groupsNeed", "groupsHave",
                                  "approvalsUnreadable", "approvalsBlocked", "ticketRequired", "ticketPresent", "excepted", "failed"]
        guard Set(o.keys).isSubset(of: known), let k = (o["kind"] as? String).flatMap(Kind.init) else { return nil }
        f.kind = k
        func b(_ key: String, _ def: Bool) -> Bool { o[key] as? Bool ?? def }
        func n(_ key: String) -> Int { o[key] as? Int ?? 0 }
        f.count = o["count"] as? Int ?? 1
        f.passcode = o["passcode"] as? Bool
        f.auditUnwritable = b("auditUnwritable", false)
        f.mdmViewer = b("mdmViewer", false); f.mdmDeployOff = b("mdmDeployOff", false); f.mdmRollbackOff = b("mdmRollbackOff", false)
        f.mdmBlocked = b("mdmBlocked", false); f.mdmBulkMax = o["mdmBulkMax"] as? Int
        f.observer = b("observer", false); f.macObserver = b("macObserver", false); f.loginUnknown = b("loginUnknown", false)
        f.teamRoleDenied = b("teamRoleDenied", false); f.commitUnverified = b("commitUnverified", false)
        f.fileProblems = b("fileProblems", false); f.teamStale = b("teamStale", false); f.phoneOff = b("phoneOff", false)
        f.rollbackAllowed = b("rollbackAllowed", true); f.bulkMax = o["bulkMax"] as? Int
        f.noRollbackTarget = b("noRollbackTarget", false)
        f.freeze = b("freeze", false); f.windowOpen = b("windowOpen", true); f.hoursOpen = b("hoursOpen", true); f.previewWindow = b("previewWindow", false)
        f.need = n("need"); f.previewNeed = n("previewNeed"); f.rollbackNeed = n("rollbackNeed"); f.bulkNeed = n("bulkNeed"); f.have = n("have")
        f.groupsNeed = n("groupsNeed"); f.groupsHave = n("groupsHave")
        f.approvalsUnreadable = b("approvalsUnreadable", false); f.approvalsBlocked = b("approvalsBlocked", false)
        f.ticketRequired = b("ticketRequired", false); f.ticketPresent = b("ticketPresent", false)
        f.excepted = o["excepted"] as? [String] ?? []; f.failed = o["failed"] as? [String] ?? []
        return f
    }

    /// The policy version: the first 12 hex digits of the SHA-256 of the facts (sorted keys), so two decisions on the
    /// same inputs carry the same version, and the audit log shows which inputs a refusal rested on.
    static func version(_ f: Facts) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: json(f), options: [.sortedKeys]) else { return "" }
        return String(SHA256.hex(d).prefix(12))
    }

    /// The audit log entry for a refusal (1154): the codes and the policy version, never a name beyond the project.
    static func auditEntry(_ d: Decision, kind: Kind, project: String, platform: String, by: String = "", at: Date) -> AuditLog.Entry? {
        guard !d.allowed else { return nil }
        return AuditLog.Entry(at: at, event: .refused, platform: platform, name: project,
                              detail: "\(kind.rawValue) refused: \(d.codes.joined(separator: ", ")); policy \(d.version)", by: by)
    }

    /// The reasons as lines for the screen: what and what to do.
    static func explain(_ d: Decision) -> [String] {
        d.reasons.map { "\($0.text) \($0.todo)" }
    }

    /// The policy in force, as text to share with the IT (1164): each rule with where it comes from. No logins, no keys.
    static func describe(managed m: ManagedConfig, rules r: TeamRules.Rules?, extras x: Extras, project: String) -> String {
        var l: [String] = [L("Policy for \(project)", "Regeln für \(project)")]
        func add(_ src: String, _ en: String, _ de: String) { l.append("· [\(src)] " + L(en, de)) }
        if m.isManaged {
            if let role = m.role { add("MDM", "role: \(role.rawValue)", "Rolle: \(role.rawValue)") }
            if m.allowDeployFromPhone == false { add("MDM", "no deploys from the iPhone", "keine Deploys vom iPhone") }
            if m.allowRollbackFromPhone == false { add("MDM", "no rollbacks from the iPhone", "keine Rollbacks vom iPhone") }
            if m.blocked(project) { add("MDM", "this project is blocked", "dieses Projekt ist gesperrt") }
            if let b = m.maxBulkDeploy { add("MDM", "at most \(b) projects at once", "höchstens \(b) Projekte auf einmal") }
            if m.readOnly(project) { add("MDM", "this project is look only", "dieses Projekt ist „nur ansehen“") }
            if let a = m.requireApprovals, a > 0 { add("MDM", "at least \(a) approval(s)", "mindestens \(a) Freigabe(n)") }
            if let t = m.allowedDeployTargets { let s = t.joined(separator: ", "); add("MDM", "deploy targets: \(s)", "Deploy-Ziele: \(s)") }
            if let w = m.workHours { let s = TeamRules.says(w); add("MDM", "production hours: \(s)", "Produktions-Zeiten: \(s)") }
            if let f = m.freezeCalendar, !f.isEmpty { let s = f.map { "\($0.from)–\($0.to)" }.joined(separator: ", "); add("MDM", "freezes: \(s)", "Freezes: \(s)") }
        }
        if let r {
            add("team", "approvals: \(r.approvals)", "Freigaben: \(r.approvals)")
            if r.approvalsFromGroups > 0 { add("team", "approvals from \(r.approvalsFromGroups) groups", "Freigaben aus \(r.approvalsFromGroups) Gruppen") }
            if let h = r.approvalsValidHours { add("team", "approvals count for \(h) h", "Freigaben gelten \(h) h") }
            if !r.freeze.isEmpty { add("team", "freezes: \(r.freeze.map { "\($0.from)–\($0.to)" }.joined(separator: ", "))", "Freezes: \(r.freeze.map { "\($0.from)–\($0.to)" }.joined(separator: ", "))") }
            if let w = r.window, !w.isEmpty { let s = w.map(TeamRules.says).joined(separator: "; "); add("team", "window: \(s)", "Fenster: \(s)") }
            if !r.phoneDeploy { add("team", "no production deploys from the iPhone", "keine Produktions-Deploys vom iPhone") }
            if let h = r.phoneHours, !h.isEmpty { let s = h.map(TeamRules.says).joined(separator: "; "); add("team", "iPhone hours: \(s)", "iPhone-Zeiten: \(s)") }
            if !r.observers.isEmpty { add("team", "\(r.observers.count) observer(s)", "\(r.observers.count) Beobachter") }
        } else {
            add("team", "no deploy-center.json read", "keine deploy-center.json gelesen")
        }
        if x.previewApprovals > 0 || x.previewWindow { add("team", "previews: \(x.previewApprovals) approval(s)\(x.previewWindow ? ", window" : "")", "Previews: \(x.previewApprovals) Freigabe(n)\(x.previewWindow ? ", Fenster" : "")") }
        if !x.rollbackAllow { add("team", "no rollbacks from the iPhone", "keine Rollbacks vom iPhone") }
        if x.rollbackApprovals > 0 { add("team", "rollbacks: \(x.rollbackApprovals) approval(s)", "Rollbacks: \(x.rollbackApprovals) Freigabe(n)") }
        if let b = x.bulkMax { add("team", "at most \(b) projects at once", "höchstens \(b) Projekte auf einmal") }
        if x.requireTicket { add("team", "a ticket is needed", "ein Ticket ist nötig") }
        for e in x.exceptions where e.project == project || e.project == "*" {
            add("team", "exception: \(e.rule) until \(e.until) (\(e.reason))", "Ausnahme: \(e.rule) bis \(e.until) (\(e.reason))")
        }
        add("app", "cancel is always allowed", "Abbrechen ist immer erlaubt")
        l.append(L("Order: ", "Reihenfolge: ") + order.joined(separator: " → "))
        return l.joined(separator: "\n")
    }

    /// Where this device is stricter than the team file (1165): set locally or by the MDM, not in deploy-center.json.
    static func drift(managed m: ManagedConfig, rules r: TeamRules.Rules?, extras x: Extras, project: String) -> [String] {
        var out: [String] = []
        if m.allowDeployFromPhone == false, r?.phoneDeploy ?? true {
            out.append(L("The MDM turns deploys from the iPhone off; the team file allows them.", "Das MDM schaltet Deploys vom iPhone aus; die Teamdatei erlaubt sie."))
        }
        if m.allowRollbackFromPhone == false, x.rollbackAllow {
            out.append(L("The MDM turns rollbacks off; the team file allows them.", "Das MDM schaltet Rollbacks aus; die Teamdatei erlaubt sie."))
        }
        if m.blocked(project) {
            out.append(L("The MDM blocks \(project); the team file does not.", "Das MDM sperrt \(project); die Teamdatei nicht."))
        }
        if let a = m.maxBulkDeploy, a < (x.bulkMax ?? Int.max) {
            out.append(L("The MDM allows \(a) projects at once; the team file \(x.bulkMax.map(String.init) ?? "any").",
                         "Das MDM erlaubt \(a) Projekte auf einmal; die Teamdatei \(x.bulkMax.map(String.init) ?? "beliebig viele")."))
        }
        if m.role == .viewer {
            out.append(L("The MDM sets this iPhone to look only.", "Das MDM stellt dieses iPhone auf „nur ansehen“."))
        }
        return out
    }

    /// The rules a team file gives each project, normalized as `deploys policy rules` prints them (1274, 1275): the same
    /// file gives the same rules on the phone and on the Mac. Project names: the file's projects and its ignored list.
    static func export(_ data: Data) -> [String: [String: Any]] {
        let f = TeamRules.parse(data)
        var out: [String: [String: Any]] = [:]
        for name in f.projects.keys.sorted() {
            let r = TeamRules.rules(for: name, in: f), x = extras(data, project: name)
            out[name] = [
                "approvals": r.approvals, "approvalsValidHours": r.approvalsValidHours.map { $0 as Any } ?? NSNull(), "freeze": r.freeze.count,
                "window": r.window?.count ?? 0, "blockOnChangesRequested": r.blockOnChangesRequested, "ignored": r.ignored,
                "phoneDeploy": r.phoneDeploy, "phoneHours": r.phoneHours?.count ?? 0,
                "previewApprovals": x.previewApprovals, "previewWindow": x.previewWindow, "rollbackAllow": x.rollbackAllow,
                "rollbackApprovals": x.rollbackApprovals, "bulkMax": x.bulkMax.map { $0 as Any } ?? NSNull(), "bulkApprovals": x.bulkApprovals,
                "requireTicket": x.requireTicket, "exceptions": x.exceptions.filter { $0.project == name || $0.project == "*" }.map(\.rule).sorted(),
            ]
        }
        return out
    }

    /// The exceptions for a report (1183): each with its end, ended ones marked.
    static func reportLines(_ list: [Exception], now: Date) -> [String] {
        list.map { e in
            let over = (TeamRules.end(of: e.until) ?? .distantPast) <= now
            return "\(e.project): \(e.rule) " + L("until", "bis") + " \(e.until)" + (over ? L(" (ended)", " (abgelaufen)") : "") + " – \(e.reason)"
        }
    }
}
