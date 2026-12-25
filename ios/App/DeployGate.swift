// Deploy Center for iPhone — The gate in front of every production deploy, bulk deploy, rollback and cancel from the
// phone: the team rules of deploy-center.json, the managed configuration and the approvals of the commit that would go
// live go into Policy.decide (Policy.swift), as `deploys` does on the Mac (lib/team.sh team_gate). A refusal comes back
// with its reasons, the lock under the button (Approvals.Lock) and an audit entry, and nothing is started.
//
// Which rules: the phone's own reading of the file; without one (it could not be read) the Mac's team block while it is
// younger than an hour (TeamSync); else none, and a production deploy or rollback is refused (fail closed). A repository
// with no team file at all has no team rules, as on the Mac; the managed configuration still counts.
//
// Two steps, as the store calls them: `need` (before GitHub is asked for approvals, so a project that needs none costs
// no request), then `decide`. Pure logic, Foundation only: ios/Tests/deploy-gate-tests.swift runs it with made-up input.
// Nothing here asks the network, Face ID or a host.

import Foundation

enum DeployGate {
    /// What reading deploy-center.json gave.
    enum TeamRead: Equatable {
        case found(Data)
        /// GitHub said there is none (404 for both names), or there is no repository to read it from.
        case none
        /// It could not be read (offline, rate limit, no rights, an answer that is no file): not "no rules".
        case unreadable(String)
    }

    struct Input {
        var kind: Policy.Kind
        /// The name in deploy-center.json (the CLI's project name).
        var project: String
        /// The commit that would go live; the deploy pins it, so what was approved is what goes live.
        var sha: String?
        var managed = ManagedConfig()
        var team: TeamRead = .none
        /// The Mac's phone feed: while it says deploys are closed (`deploys freeze`), that is a freeze here too.
        var feed: PhoneFeed? = nil
        /// The Mac's team block and this project's key in it, for when the phone could not read the file itself.
        var mac: DeploySnapshot.Team? = nil
        var macKey: String? = nil
        /// The GitHub login of this phone's token; nil: not known.
        var login: String? = nil
        /// The login's teams as "@org/slug" (the team file's roles); nil: not asked or not readable.
        var teams: [String]? = nil
        /// The members of the teams in "observers" and "approverGroups"; nil: not asked, a missing team: not readable.
        var teamMembers: TeamRules.Members? = nil
        /// GitHub's word on the commit's signature (requireSignedCommits); nil: not asked or not readable.
        var verified: Bool? = nil
        /// The Mac's block cannot stand in for an unreadable team file: it does not say who may change something.
        var restricted = false
        /// A Render service action (pause, restart, auto-deploy), asked like a cancel.
        var service = false
        /// What GitHub said about the approvals; nil: not asked (none needed).
        var approvals: ApprovalFetch.Result? = nil
        /// Pull request titles read for the ticket check alone, when no approvals are needed.
        var titles: [String] = []
        /// The commit message, for requireTicket (the pull request titles come with `approvals`).
        var message = ""
        /// The newest successful production deploy in the history, for requireRollbackPlan; nil: none or not readable.
        var lastLive: Date? = nil
        var count = 1
        var passcode: Bool? = nil
        var auditUnwritable = false
        var now = Date()
        var local = TimeZone.current
    }

    struct Outcome: Equatable {
        var decision: Policy.Decision
        var allowed: Bool { decision.allowed }
        /// What to show: one line per reason (the approvals' lock where it fits), in Policy's order.
        var lines: [String]
        /// The lock of the deploy button when approvals hold it back.
        var lock: Approvals.Lock?
        /// The commit to deploy (pinned). nil: the branch head, as before (only when no approvals are needed).
        var sha: String?
        /// Approvals needed for this action, and the ones that count (after approvalsValidHours).
        var need: Int
        var have: [TeamRules.Approval]
        var rules: TeamRules.Rules?
    }

    /// The rules, the policy extras, when they were read (nil: just now, by the phone) and the stages that failed.
    static func rules(_ i: Input) -> (rules: TeamRules.Rules?, extras: Policy.Extras, teamAt: Date?, failed: [String]) {
        switch i.team {
        case .found(let data):
            // A build cancel goes ahead with a broken file. A service action does not: a broken "phoneUsers" or "roles" would let everyone through.
            let broken = i.service && Roles.parse(data).problems.contains { p in ["roles", "phoneUsers", "not a JSON object"].contains { p.hasPrefix($0) } }
            return (TeamRules.rules(for: i.project, in: TeamRules.parse(data)), Policy.extras(data, project: i.project), nil, broken ? ["projects"] : [])
        case .none:
            // No team file: no team rules, as on the Mac. Empty rules, so the managed configuration's minimum still counts.
            return (TeamRules.Rules(), Policy.Extras(), nil, [])
        case .unreadable:
            switch TeamSync.pick(phoneAt: nil, mac: i.restricted ? nil : i.mac, now: i.now) {
            case .mac(let at):
                // The Mac's block carries what this project needs, not the whole file: the approvals it named.
                var r = TeamRules.Rules()
                r.approvals = i.macKey.flatMap { i.mac?.approvals?[$0]?.need } ?? 0
                return (r, Policy.Extras(), at, [])
            case .phone, .none:
                // No rules to decide with: a change refuses (check.failed); cancelling only stops something and goes ahead.
                return (nil, Policy.Extras(), nil, i.kind == .cancel && !i.restricted ? [] : ["projects"])
            }
        }
    }

    static func context(_ i: Input) -> Policy.Context {
        let (r, x, at, failed) = rules(i)
        var c = Policy.Context()
        c.managed = i.managed; c.rules = r; c.extras = x; c.teamAt = at; c.login = i.login
        c.approvals = i.approvals?.answer
        c.changesRequested = i.approvals?.changesRequested ?? []
        c.passcode = i.passcode; c.auditUnwritable = i.auditUnwritable
        c.ticketText = ([i.message] + (i.approvals?.titles ?? i.titles)).joined(separator: "\n")
        c.count = i.count; c.now = i.now; c.local = i.local; c.failed = failed
        // Closed without a next change: until further notice.
        if let f = i.feed, f.closed(at: i.now) == true {
            c.macFreezeUntil = f.freeze?.changesAt.flatMap { ISO8601DateFormatter().date(from: $0) } ?? .distantFuture
        }
        // Observer mode on the Mac, as long as the feed that says so is from today.
        if let f = i.feed, f.fresh(now: i.now) { c.macObserver = f.readonly?.on == true }
        if case .found(let data) = i.team { c.macOnly = TeamPolicy.macOnly(data, project: i.project) }
        c.lastLive = i.lastLive
        c.teams = i.teams.map(Set.init); c.teamMembers = i.teamMembers ?? [:]; c.verified = i.verified
        return c
    }

    /// The approvals <i.kind> needs, before GitHub is asked: 0 means the approvals are not read at all.
    static func need(_ i: Input) -> Int {
        var probe = i
        probe.approvals = ApprovalFetch.Result()
        let f = Policy.facts(i.kind, project: i.project, context(probe))
        switch i.kind {
        case .deploy: return max(f.need, f.groupsNeed)
        case .bulk: return max(f.need, f.bulkNeed, f.groupsNeed)
        case .preview: return f.previewNeed
        case .rollback: return f.rollbackNeed
        case .cancel: return 0
        }
    }

    /// Whether the person needs to know who the token is before the decision: observers, roles or phoneUsers are
    /// listed, or approvals are needed.
    static func needsLogin(_ i: Input) -> Bool {
        let r = rules(i)
        return need(i) > 0 || !(r.rules?.observers.isEmpty ?? true) || r.extras.directory.limitsWho
    }

    /// Whether the team file gives roles to teams, so the login's teams are read.
    static func needsTeams(_ i: Input) -> Bool { rules(i).extras.directory.roles.keys.contains(where: Roles.isTeam) }

    /// Whether approvals that are still missing hold the action back (the badge counts these); unreadable ones do not count.
    static func awaitsApproval(_ o: Outcome) -> Bool {
        o.decision.reasons.contains { $0.code == "approval.missing" || $0.code == "approval.groups" }
    }

    static func decide(_ i: Input) -> Outcome {
        let c = context(i)
        let d = Policy.decide(i.kind, project: i.project, c)
        let need = self.need(i)
        let r = c.rules
        var have: [TeamRules.Approval] = []
        var expired: [(TeamRules.Approval, Int?)] = []
        if case .found(let all)? = c.approvals {
            let e = TeamRules.expire(all, validHours: r?.approvalsValidHours, now: i.now)
            have = e.have; expired = e.expired
        }
        let lock = need > 0 ? Approvals.lock(check(i.approvals, need: need, have: have.count, block: r?.blockOnChangesRequested ?? false)) : nil
        var lines: [String] = []
        for reason in d.reasons {
            switch reason.code {
            case "approval.unreadable", "approval.blocked", "approval.missing":
                lines.append(lock.map { Approvals.lockText($0, now: i.now) } ?? "\(reason.text) \(reason.todo)")
                if reason.code == "approval.missing" {
                    if !expired.isEmpty, let h = r?.approvalsValidHours {
                        let who = expired.map { "\($0.0.user) (\(Approvals.via($0.0.via)), \(TeamRules.ageText($0.1)))" }.joined(separator: ", ")
                        lines.append(L("Expired (approvals count for \(h) h): \(who). Ask again.",
                                       "Abgelaufen (Freigaben gelten \(h) h): \(who). Neu anfragen."))
                    }
                    if let pr = i.approvals?.pulls.first {
                        lines.append(L("A teammate who may push can approve PR #\(pr.number). Your own reviews and labels do not count.",
                                       "Jemand mit Schreibrechten kann PR #\(pr.number) freigeben. Eigene Reviews und Labels zählen nicht."))
                    }
                }
            case "approval.groups":
                let groups = r?.approverGroups ?? [:]
                let covered = TeamRules.groupsCovered(have, groups: groups, members: c.teamMembers)
                let open = groups.keys.sorted().filter { !covered.contains($0) }.joined(separator: ", ")
                let n = r?.approvalsFromGroups ?? 0
                lines.append(L("Locked: approvals from \(covered.count) of \(n) groups. Still open: \(open).",
                               "Gesperrt: Freigaben aus \(covered.count) von \(n) Gruppen. Noch offen: \(open)."))
            case "freeze.active":
                lines.append("\(reason.text) \(reason.todo)")
                if let end = c.macFreezeUntil {
                    let span = Freeze.Span(start: i.now, end: end, sources: [.mac], reason: i.feed?.freeze?.reason)
                    lines.append(Freeze.banner(span, now: i.now, zone: i.local))
                }
            case "role.observer":
                lines.append("\(reason.text) \(reason.todo)")
                let lost = (r.map(TeamRules.teamsNamed) ?? []).filter { t in c.teamMembers[t] == nil && (r?.observers.contains { $0.login.lowercased() == t } ?? false) }
                if !lost.isEmpty {
                    let names = lost.joined(separator: ", ")
                    lines.append(L("The members of \(names) could not be read (the token needs read:org), so you count as an observer.",
                                   "Die Mitglieder von \(names) waren nicht lesbar (das Token braucht read:org), daher giltst du als Beobachter."))
                }
            case "role.team":
                lines.append("\(reason.text) \(reason.todo)")
                if let note = Roles.effective(login: i.login, teams: c.teams, in: c.extras.directory, mdm: nil).note { lines.append(note) }
            case "check.failed":
                lines.append("\(reason.text) \(reason.todo)")
                if case .unreadable(let why) = i.team {
                    lines.append(L("deploy-center.json could not be read (\(why)).", "deploy-center.json ließ sich nicht lesen (\(why))."))
                } else if i.service, case .found = i.team {
                    lines.append(L("deploy-center.json has errors (deploys team validate).", "deploy-center.json hat Fehler (deploys team validate)."))
                }
            case "team.file":
                let problems = (r?.problems ?? []) + c.extras.problems
                lines.append("\(reason.text) \(reason.todo)" + (problems.isEmpty ? "" : " " + problems.prefix(3).joined(separator: "; ")))
            case "phone.off" where !c.macOnly.isEmpty:
                let names = c.macOnly.joined(separator: ", ")
                lines.append(L("deploy-center.json has rules this iPhone cannot check (\(names)). Deploy from a Mac.",
                               "deploy-center.json hat Regeln, die dieses iPhone nicht prüfen kann (\(names)). Vom Mac deployen."))
            default:
                lines.append("\(reason.text) \(reason.todo)")
            }
        }
        // Pinned: with approvals the approved commit, without them the commit the person saw (as before).
        return Outcome(decision: d, lines: lines, lock: d.allowed ? nil : lock, sha: i.sha, need: need, have: have, rules: r)
    }

    /// The whole gate, as the store runs it before Face ID: the team file (from <teamRepo>, the managed configuration's
    /// teamFileRepo or the project's repository), the token's login when it matters, the approvals of <input.sha> in
    /// <repo> only when some are needed, then the decision. Only reads, through <s>.
    static func run(_ s: ApprovalSource, teamRepo: String?, repo: String?, input: Input) async -> Outcome {
        let team = teamRepo == nil ? TeamRead.none : await ApprovalFetch.teamFile(s, repo: teamRepo!)
        return await run(s, team: team, repo: repo, input: input)
    }

    /// The same with the team file already read (the store keeps the last reading, so a cancel asks for nothing).
    /// <input.login> set: not asked again.
    static func run(_ s: ApprovalSource, team: TeamRead, repo: String?, input: Input) async -> Outcome {
        var i = input
        i.team = team
        if i.login == nil, needsLogin(i), s.hasToken { i.login = await ApprovalFetch.me(s).0 }
        if i.teams == nil, s.hasToken, needsTeams(i) { i.teams = await ApprovalFetch.teams(s) }
        if i.teamMembers == nil, s.hasToken, let r = rules(i).rules {
            var found: TeamRules.Members = [:]
            for t in TeamRules.teamsNamed(r) { found[t] = await ApprovalFetch.members(s, team: t) }
            i.teamMembers = found
        }
        if rules(i).extras.directory.requireSignedCommits, i.kind == .deploy || i.kind == .bulk, let repo, let sha = i.sha, !sha.isEmpty {
            i.verified = await ApprovalFetch.verified(s, repo: repo, sha: sha)
        }
        if need(i) > 0 {
            if let repo, let r = rules(i).rules {
                i.approvals = await ApprovalFetch.read(s, repo: repo, sha: i.sha, me: i.login, rules: r)
            } else {
                i.approvals = .failed(s.hasToken ? .unreadable("no GitHub repository is known for \(i.project)") : .noToken)
            }
        } else if rules(i).extras.requireTicket, !Policy.hasTicket(i.message), s.hasToken, let repo, let sha = i.sha, !sha.isEmpty {
            i.titles = await ApprovalFetch.pullTitles(s, repo: repo, sha: sha)
        }
        return decide(i)
    }

    /// The approval read as the lock's check (ApprovalLock.swift): which "could not be checked" it was.
    static func check(_ read: ApprovalFetch.Result?, need: Int, have: Int, block: Bool) -> Approvals.Check {
        var c = Approvals.Check(need: need, have: have, changesRequestedBy: read?.changesRequested.map(\.user) ?? [], blockOnChangesRequested: block)
        switch read?.problem {
        case nil where read == nil: c.readable = false
        case nil: break
        case .noToken?: c.hasToken = false
        case .offline?: c.online = false
        case .rateLimited(let at)?: c.rateLimited = true; c.resetAt = at
        case .unreadable?, .noCommit?: c.readable = false
        }
        return c
    }

    /// The audit entry of a refusal (with its codes and the policy version); nil when allowed.
    static func auditEntry(_ o: Outcome, kind: Policy.Kind, project: String, platform: String, by: String?, at: Date) -> AuditLog.Entry? {
        guard var e = Policy.auditEntry(o.decision, kind: kind, project: project, platform: platform, by: by ?? "", at: at) else { return nil }
        e.sha = o.sha
        return e
    }

    /// The audit entry of the approvals an allowed deploy went ahead with; nil when none were needed or it was refused.
    static func approvalEntry(_ o: Outcome, project: String, platform: String, by: String?, at: Date) -> AuditLog.Entry? {
        guard o.allowed, o.need > 0 else { return nil }
        return AuditLog.approvalSeen(project: project, platform: platform, sha: o.sha, approvals: o.have, need: o.need, by: by ?? "", at: at)
    }

    /// The message of a refusal: what was refused, then each reason on a line.
    static func message(_ o: Outcome, name: String, kind: Policy.Kind) -> String {
        let head: String
        switch kind {
        case .rollback: head = L("\(name) is not rolled back. Nothing was started.", "\(name) wird nicht zurückgerollt. Es wurde nichts gestartet.")
        case .cancel: head = L("The build of \(name) is not canceled.", "Der Build von \(name) wird nicht abgebrochen.")
        default: head = L("\(name) is not deployed. Nothing was started.", "\(name) wird nicht deployt. Es wurde nichts gestartet.")
        }
        return ([head] + o.lines).joined(separator: "\n")
    }
}
