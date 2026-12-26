// Deploy Center for iPhone — The store's side of the deploy gate (DeployGate.swift): before Face ID, every production
// deploy, bulk deploy, rollback and cancel from the phone asks the team rules of deploy-center.json, the managed
// configuration and the approvals of the commit on GitHub, as `deploys` does on the Mac. A refusal says why, goes to
// the audit log with its codes, and nothing is started. Only reads; the demo asks nothing.

import Foundation
import LocalAuthentication

/// The last reading of each team file, the token's login and teams, so a cancel (which only stops something) asks GitHub
/// for little or nothing.
enum GateCache {
    nonisolated(unsafe) static var team: [String: (at: Date, read: DeployGate.TeamRead)] = [:]
    nonisolated(unsafe) static var login: (token: String, login: String)?
    nonisolated(unsafe) static var teams: (token: String, cache: Roles.TeamCache)?
    /// The members of the team file's teams, each kept an hour; a team that could not be read is asked again.
    nonisolated(unsafe) static var members: [String: (at: Date, logins: [String])] = [:]
    /// Whether the last reading of each file said who or what may change (roles, phoneUsers, requireSignedCommits).
    nonisolated(unsafe) static var restricted: [String: Bool] = [:]
    /// A cached reading counts this long for a cancel; a deploy or rollback always reads again.
    static let maxAge: TimeInterval = 3600
}

extension PhoneStore {
    /// The members of the teams in "observers" and "approverGroups" of <i>'s team file, from the last hour or GitHub.
    private func teamMembers(_ gh: GitHub, token: String, _ i: DeployGate.Input) async -> TeamRules.Members {
        var out: TeamRules.Members = [:]
        guard !token.isEmpty, let r = DeployGate.rules(i).rules else { return out }
        for t in TeamRules.teamsNamed(r) {
            let key = token + "\n" + t
            if let c = GateCache.members[key], Date().timeIntervalSince(c.at) < GateCache.maxAge { out[t] = c.logins }
            else if let l = await ApprovalFetch.members(gh, team: t) { GateCache.members[key] = (Date(), l); out[t] = l }
        }
        return out
    }

    /// The gate's input for <p>: the managed configuration, the commit, this device's passcode.
    private func gateInput(_ p: PhoneProject, _ kind: Policy.Kind, sha: String?, count: Int, message: String?) -> DeployGate.Input {
        var i = DeployGate.Input(kind: kind, project: p.name, sha: sha, managed: .current)
        i.message = message ?? p.headMsg ?? ""
        i.count = count
        i.passcode = LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        i.macKey = p.key
        i.feed = demo || ignoreLink ? nil : feed
        let token = token(.github) ?? ""
        if let l = GateCache.login, l.token == token, !token.isEmpty { i.login = l.login }
        return i
    }

    /// Where the team file is read from: the managed configuration's teamFileRepo, else the project's GitHub repository.
    private func teamPlace(_ p: PhoneProject) -> (repo: String, folder: String?)? {
        TeamRules.place(central: ManagedConfig.current.teamFileRepo, repo: p.foreignRepo ? nil : p.repo, rootDirectory: p.rootDir)
    }
    private func teamRepo(_ p: PhoneProject) -> String? { teamPlace(p)?.repo }

    /// The project's folder in that repository. A central teamFileRepo has no such folder: only its root is read.
    private func teamFolder(_ p: PhoneProject) -> String? { teamPlace(p)?.folder }

    /// The team's freeze times of the file as last read for this project: no request, nothing written; empty when unread.
    func cachedTeamFreezes(_ p: PhoneProject) -> [TeamRules.Freeze] {
        guard let repo = teamRepo(p), let c = GateCache.team[repo + "\n" + (teamFolder(p) ?? "")] else { return [] }
        var input = gateInput(p, .deploy, sha: nil, count: 1, message: nil)
        input.team = c.read
        return DeployGate.rules(input).rules?.freeze ?? []
    }

    /// The decision for <kind> on <p>, reading GitHub (a cancel takes a team file read in the last hour). `service`:
    /// pause, restart or auto-deploy, asked like a cancel but with the file read anew. `checkLog`: a change is about to be
    /// made or shown, so the audit log is tried (it writes a file as large as the log: not for the badges and background
    /// questions). Says and records nothing.
    func gate(_ p: PhoneProject, _ kind: Policy.Kind, sha: String?, count: Int = 1, message: String? = nil,
              checkLog: Bool = false, service: Bool = false) async -> DeployGate.Outcome {
        let token = token(.github) ?? ""
        let gh = GitHub(token: token)
        let input = gateInput(p, kind, sha: sha, count: count, message: message)
        let repo = p.foreignRepo ? nil : p.repo
        let team: DeployGate.TeamRead
        var restricted: Bool?
        if let t = teamRepo(p) {
            // Two projects of one repository can have their own files: kept per folder.
            let folder = teamFolder(p), key = t + "\n" + (folder ?? "")
            if kind == .cancel, !service, let c = GateCache.team[key], Date().timeIntervalSince(c.at) < GateCache.maxAge {
                team = c.read
            } else {
                team = await ApprovalFetch.teamFile(gh, repo: t, rootDirectory: folder)
                GateCache.team[key] = (Date(), team)
                switch team {
                case .found(let data):
                    let who = Roles.parse(data)
                    GateCache.restricted[key] = who.limitsWho || who.requireSignedCommits
                case .none: GateCache.restricted[key] = false
                case .unreadable: break
                }
            }
            restricted = GateCache.restricted[key]
        } else { team = .none }
        var i = input
        i.team = team
        if checkLog { i.auditUnwritable = !AuditTrail.writable() }
        // Never read: a change does not trust the Mac's block; only stopping a build goes on.
        i.restricted = service || restricted ?? (kind != .cancel)
        i.service = service
        // requireRollbackPlan: the history says when production last worked; a history that cannot be read says nothing.
        if kind == .deploy || kind == .bulk, DeployGate.rules(i).rules?.requireRollbackPlan == true {
            i.lastLive = DeployRecord.lastLive(await history(p, quiet: true, limit: 50))
        }
        if i.login == nil, !token.isEmpty, kind != .cancel || DeployGate.needsLogin(i), let l = await ApprovalFetch.me(gh).0 {
            GateCache.login = (token, l); i.login = l
        }
        // Teams are kept an hour (GitHub /user/teams costs a call).
        if let login = i.login, !token.isEmpty, DeployGate.needsTeams(i) {
            if let c = GateCache.teams, c.token == token, c.cache.valid(for: login, now: Date()) {
                i.teams = c.cache.teams
            } else if let t = await ApprovalFetch.teams(gh) {
                GateCache.teams = (token, .init(login: login, teams: t, fetched: Date())); i.teams = t
            }
        }
        i.teamMembers = await teamMembers(gh, token: token, i)
        let ready = i
        return await DeployGate.run(gh, team: team, repo: repo, input: ready)
    }

    /// For the page "Policy": the gate's input with the team file as it reads now. The demo shows its made-up company.
    func policyInput(_ p: PhoneProject) async -> DeployGate.Input {
        var i = gateInput(p, .deploy, sha: p.foreignRepo ? nil : p.headSha, count: 1, message: nil)
        i.auditUnwritable = !AuditTrail.writable()
        if demo {
            i.managed = ManagedConfig.read(DemoEnterprise.managed)
            i.team = .found(Data(DemoEnterprise.teamFile.utf8))
            i.login = "dev-one"; i.teams = ["@example/release"]
        } else if let t = teamRepo(p) {
            let token = token(.github) ?? ""
            i.team = await ApprovalFetch.teamFile(GitHub(token: token), repo: t, rootDirectory: teamFolder(p))
            i.teamMembers = await teamMembers(GitHub(token: token), token: token, i)
            noteProfiles(p, i.team)
        }
        return i
    }

    /// Keeps this month's profile points for the report over time. An unreadable file says nothing about the rules.
    private func noteProfiles(_ p: PhoneProject, _ team: DeployGate.TeamRead) {
        let file: Data?
        switch team {
        case .found(let data): file = data
        case .none: file = nil
        case .unreadable: return
        }
        let month = WeeklyReport.month(Date(), zone: .current)
        var list = Self.profileHistory
        for profile in PolicyCheck.Profile.allCases {
            let f = PolicyCheck.fulfilment(profile, teamFile: file, project: p.name)
            list = WeeklyReport.record(.init(month: month, project: p.key, profile: profile.rawValue, met: f.met, total: f.total), in: list)
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: WeeklyReport.profileHistoryKey)
    }

    static var profileHistory: [WeeklyReport.ProfileSnapshot] {
        UserDefaults.standard.data(forKey: WeeklyReport.profileHistoryKey)
            .flatMap { try? JSONDecoder().decode([WeeklyReport.ProfileSnapshot].self, from: $0) } ?? []
    }

    /// "What if I deploy <p> now?": what deploy() asks before Face ID, without saying, recording or starting anything.
    func simulateDeploy(_ p: PhoneProject) async -> PolicyPreview.Simulation {
        var blockers: [String] = []
        let outcome: DeployGate.Outcome
        if demo {
            var i = await policyInput(p)
            i.approvals = ApprovalFetch.Result()    // nobody has approved in the demo
            outcome = DeployGate.decide(i)
        } else {
            if offline { blockers.append(L("This iPhone is offline.", "Dieses iPhone ist offline.")) }
            if let why = Roles.refusal(.deploy, Roles.current(), managed: .current, project: p.name, bulk: nil) { blockers.append(why) }
            if let b = PolicyCheck.banner(policyViolations.filter { $0.severity == .block }) { blockers.append(b.text) }
            outcome = await gate(p, .deploy, sha: p.foreignRepo ? nil : p.headSha, checkLog: true)
        }
        if running[p.key] != nil || p.building { blockers.append(L("A build of this project is running.", "Ein Build dieses Projekts läuft.")) }
        return PolicyPreview.simulation(blockers: blockers, gate: outcome, project: p.name, shown: p.shownName)
    }

    /// The GitHub login of the key in use; nil when unknown (the audit log then names the device).
    var auditLogin: String? {
        let current = token(.github) ?? ""
        return GateCache.login.flatMap { !current.isEmpty && $0.token == current ? $0.login : nil }
    }

    /// The host took the deploy; `p.headSha` is the commit that was sent. Details are English: auditors and scripts read them.
    func deploySent(_ p: PhoneProject) {
        IncidentStore.record(.redeploy, project: p.key, text: L("Started from the iPhone", "Vom iPhone gestartet"))
        AuditTrail.record(.init(at: Date(), event: .deployStarted, platform: p.provider.rawValue, name: p.shownName,
                                detail: "Started from the iPhone", by: auditLogin ?? "", sha: p.foreignRepo ? nil : p.headSha))
    }

    func rollbackSent(_ p: PhoneProject, to target: RollbackTarget) {
        let to = target.sha.map { String($0.prefix(7)) } ?? target.id
        rollbackSent(p, to: target, noted: L("To \(to)", "Auf \(to)"))
    }
    /// `noted`: the line in the incident's timeline. Written only once the host took the call: its texts read it as "rolled back".
    func rollbackSent(_ p: PhoneProject, to target: RollbackTarget, noted: String) {
        IncidentStore.record(.rollback, project: p.key, text: noted)
        IncidentStore.noteRollback(project: p.key, text: noted)
        AuditTrail.record(.init(at: Date(), event: .rollbackStarted, platform: p.provider.rawValue, name: p.shownName,
                                detail: "To \(target.sha.map { String($0.prefix(7)) } ?? target.id)", by: auditLogin ?? "", sha: target.sha))
    }

    func rollbackFailed(_ p: PhoneProject) {
        IncidentStore.record(.note, project: p.key, text: L("Rollback failed", "Rollback fehlgeschlagen"))
    }

    func runUnclear(_ p: PhoneProject, sha: String?, detail: String) {
        AuditTrail.record(.init(at: Date(), event: .unclear, platform: p.provider.rawValue, name: p.shownName,
                                detail: detail, by: auditLogin ?? "", sha: p.foreignRepo ? nil : sha, attempt: String(UUID().uuidString.prefix(8))))
    }

    /// The gate before Face ID. Allowed: the outcome (its `sha` is the commit to pin). Refused: says why (unless <quiet>),
    /// writes the refusal with its codes to the audit log, and returns nil: nothing may start then.
    func passGate(_ p: PhoneProject, _ kind: Policy.Kind, sha: String?, count: Int = 1, message: String? = nil,
                  quiet: Bool = false) async -> DeployGate.Outcome? {
        let o = await gate(p, kind, sha: sha, count: count, message: message, checkLog: true)
        let at = Date(), by = auditLogin
        gateLocks[p.key] = o.allowed ? nil : o
        if kind == .deploy { gateChecks[p.key] = GateCheck(o, at: at) }
        if o.allowed {
            if let e = DeployGate.approvalEntry(o, project: p.shownName, platform: p.provider.rawValue, by: by, at: at) { AuditTrail.record(e) }
            return o
        }
        if let e = DeployGate.auditEntry(o, kind: kind, project: p.shownName, platform: p.provider.rawValue, by: by, at: at) { AuditTrail.record(e) }
        if !quiet { say(DeployGate.message(o, name: p.shownName, kind: kind), error: true, project: p.key) }
        return nil
    }

    /// Pause, resume, restart and the auto-deploy switch of a Render service: roles, phoneUsers and observers of the team
    /// file, no approvals. Refused: says why, records it, and nothing may change.
    func passServiceGate(_ p: PhoneProject) async -> Bool {
        let o = await gate(p, .cancel, sha: nil, service: true)
        if o.allowed { return true }
        let current = token(.github) ?? ""
        let by = GateCache.login.flatMap { !current.isEmpty && $0.token == current ? $0.login : nil }
        if let e = DeployGate.auditEntry(o, kind: .deploy, project: p.shownName, platform: p.provider.rawValue, by: by, at: Date()) { AuditTrail.record(e) }
        say(([L("\(p.shownName): nothing was changed.", "\(p.shownName): Es wurde nichts geändert.")] + o.lines).joined(separator: "\n"),
            error: true, project: p.key)
        return false
    }

    /// Why a deploy of <p> would be refused right now, so a failure note leaves "Deploy again" out and says why.
    /// nil: no reason, or no answer by <until> (the tap asks the same again). Says and records nothing.
    func redeployRefusal(_ p: PhoneProject, until: Date) async -> String? {
        guard !demo else { return nil }
        if let why = localRefusal(p) { return why }
        let o = await gateAnswer(p, until: until)
        return o.flatMap { $0.allowed ? nil : $0.lines.first }
    }

    /// What refuses a deploy of <p> without asking anyone: the role and a blocking company policy. No break-glass
    /// lifts these, so a shortcut can say so instead of opening the question.
    func localRefusal(_ p: PhoneProject) -> String? {
        if let why = Roles.refusal(.deploy, Roles.current(), managed: .current, project: p.name, bulk: nil) { return why }
        return PolicyCheck.banner(policyViolations.filter { $0.severity == .block })?.text
    }

    /// The deploy gate's answer for <p> in the background, or nil when none came by <until>. Says and records nothing.
    func gateAnswer(_ p: PhoneProject, until: Date) async -> DeployGate.Outcome? {
        let left = until.timeIntervalSinceNow
        guard left > 0 else { return nil }
        return await withTaskGroup(of: DeployGate.Outcome?.self) { g in
            g.addTask {
                await HTTP.$inBackground.withValue(true) { await self.gate(p, .deploy, sha: p.foreignRepo ? nil : p.headSha) }
            }
            g.addTask { try? await Task.sleep(for: .seconds(left)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
    }

    /// For is:needs-approval: known only once `approvalsOpen` found approvals missing for the waiting commit.
    func approvalStatus(_ p: PhoneProject) -> Approvals.Status? {
        p.headSha.flatMap { approvalsSeen[p.key + "@" + $0]?.open == true ? .needed(have: 0, need: 1) : nil }
    }

    /// How many waiting projects are held back by missing approvals: each is asked the deploy gate, and an answer
    /// counts for 15 minutes per commit. A project whose approvals cannot be read is not counted. Says and records nothing.
    func approvalsOpen() async -> Int {
        var n = 0
        for p in projects where p.group == .waiting && !p.foreignRepo {
            guard let repo = p.repo, let sha = p.headSha, ManagedConfig.current.repoAllowed(repo) else { continue }
            let key = p.key + "@" + sha
            var known = approvalsSeen[key]
            if !offline, RateGate.until == nil, known.map({ Date().timeIntervalSince($0.at) >= 15 * 60 }) ?? true {
                let o = await gate(p, .deploy, sha: sha)
                known = (DeployGate.awaitsApproval(o), Date())
                approvalsSeen[key] = known
            }
            if known?.open == true { n += 1 }
        }
        return n
    }

    /// When the deploy question opens: the same gate, so a deploy that will be refused shows its lock before the tap and
    /// nobody is asked for Face ID for it. Writes nothing to the audit log; the tap runs the gate again.
    func precheckDeploy(_ p: PhoneProject, checkLog: Bool = true) async {
        guard !demo, !offline, running[p.key] == nil else { return }
        let o = await gate(p, .deploy, sha: p.foreignRepo ? nil : p.headSha, checkLog: checkLog)
        // The detail was left meanwhile: a read cut off by that must not leave a lock behind.
        guard !Task.isCancelled else { return }
        gateLocks[p.key] = o.allowed ? nil : o
        gateChecks[p.key] = GateCheck(o, at: Date())
    }
}

/// What the last check of the deploy gate found, for the question and the detail.
struct GateCheck {
    let at: Date
    let approvers: [String]
    /// "1 of 2 approvals (team rules). Counts 5 h more"; nil when the rules ask for none.
    let note: String?

    init(_ o: DeployGate.Outcome, at: Date) {
        self.at = at
        approvers = o.have.map(\.user)
        guard o.need > 0 else { note = nil; return }
        var text = L("\(o.have.count) of \(o.need) approvals (team rules).", "\(o.have.count) von \(o.need) Freigaben (Teamregeln).")
        // The approval that runs out first among those needed: the newest <need> ones count the longest.
        let given = o.have.compactMap(\.at).sorted(by: >)
        if given.count >= o.need, let left = Approvals.remainingText(at: given[o.need - 1], validHours: o.rules?.approvalsValidHours, now: at) {
            text += " " + left
        }
        note = text
    }
}
