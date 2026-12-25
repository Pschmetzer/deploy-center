// Deploy Center for iPhone — The Vercel API client (split from Clients.swift).

import Foundation

// MARK: - Vercel

struct Vercel: Sendable {
    let http: HTTP
    let team: String?
    init(token: String, team: String?, session: URLSession = HTTP.defaultSession) {
        http = HTTP(base: "https://api.vercel.com", token: token, session: session)
        self.team = (team?.isEmpty ?? true) ? nil : team
    }
    /// A team id is letters, digits, _ and -: anything else (& or =, from a pasted value) is encoded, so it cannot add a parameter.
    static let idCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
    func t(_ path: String) -> String {
        guard let team else { return path }
        return path + (path.contains("?") ? "&" : "?") + "teamId=" + (team.addingPercentEncoding(withAllowedCharacters: Vercel.idCharacters) ?? team)
    }

    /// With no team set: one team is used, none means the personal account.
    /// `teams` is how many there are: with more than one, nobody can guess which is meant.
    static func resolveTeam(token: String, session: URLSession = HTTP.defaultSession) async throws -> (id: String?, teams: Int) {
        let r = try await HTTP(base: "https://api.vercel.com", token: token, session: session).get("/v2/teams") as? JSON
        let teams = (r?["teams"] as? [JSON]) ?? []
        return (teams.count == 1 ? teams[0].str("id") : nil, teams.count)
    }

    /// A team of the token (ideas 74 A1, A33, A40): its role there and its plan.
    struct TeamInfo: Equatable {
        var id: String
        var name: String
        var role: String?       // OWNER, MEMBER, DEVELOPER, VIEWER, BILLING …
        var plan: String?       // hobby, pro, enterprise
        var mayDeploy: Bool { ProviderRole.vercelMayDeploy(role) }
        var hobby: Bool { plan?.lowercased() == "hobby" }
    }

    static func teamInfos(_ r: JSON?) -> [TeamInfo] {
        ((r?["teams"] as? [JSON]) ?? []).compactMap { t in
            guard let id = t.str("id") else { return nil }
            return TeamInfo(id: id, name: t.str("name") ?? t.str("slug") ?? id, role: t.str("membership.role"), plan: t.str("billing.plan"))
        }
    }

    /// Every team of the token with role and plan, so a company's projects in several teams can all be read.
    static func teamDetails(token: String, session: URLSession = HTTP.defaultSession) async throws -> [TeamInfo] {
        teamInfos(try await HTTP(base: "https://api.vercel.com", token: token, session: session).get("/v2/teams?limit=100") as? JSON)
    }

    static func hobbyNote(_ plan: String?) -> String? {
        plan?.lowercased() == "hobby" ? L("A Hobby account: team features (roles, approvals, audit log) are not there.",
                                          "Ein Hobby-Konto: Teamfunktionen (Rollen, Freigaben, Audit-Log) gibt es dort nicht.") : nil
    }

    /// The token's teams by name, for the team picker in Settings (IDEEN-74 ui 1092).
    static func teams(token: String, session: URLSession = HTTP.defaultSession) async throws -> [(id: String, name: String)] {
        teamList(try await HTTP(base: "https://api.vercel.com", token: token, session: session).get("/v2/teams?limit=100") as? JSON)
    }
    static func teamList(_ r: JSON?) -> [(id: String, name: String)] {
        ((r?["teams"] as? [JSON]) ?? []).compactMap { t in t.str("id").map { ($0, t.str("name") ?? t.str("slug") ?? $0) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The name of the team this client was made for; throws when the id is no team of the token.
    func teamName() async throws -> String {
        let id = team ?? ""
        let r = try await http.get("/v2/teams/\(id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "_-"))) ?? id)") as? JSON
        return r?.str("name") ?? r?.str("slug") ?? id
    }

    /// For "Test": who the token belongs to, and how many projects it sees.
    func whoami() async throws -> String {
        let u = try await http.get("/v2/user") as? JSON
        let n = ((try? await http.get(t("/v10/projects?limit=100")) as? JSON)?["projects"] as? [JSON])?.count
        let who = u?.str("user.username") ?? u?.str("user.name") ?? "?"   // never the e-mail (1489)
        var text = n.map { L("Signed in as \(who) · \(plural($0, ("project", "Projekt"), ("projects", "Projekte"), atLeast: $0 == 100))",
                             "Angemeldet als \(who) · \(plural($0, ("project", "Projekt"), ("projects", "Projekte"), atLeast: $0 == 100))") }
            ?? L("Signed in as \(who)", "Angemeldet als \(who)")
        // The role in the chosen team, and what a Hobby account lacks.
        if let id = team, !id.isEmpty,
           let info = Self.teamInfos(try? await http.get("/v2/teams?limit=100") as? JSON).first(where: { $0.id == id }) {
            if let role = info.role { text += "\n" + L("Role in the team \(info.name): \(role)", "Rolle im Team \(info.name): \(role)") }
            // A key that can do more than the role on this phone needs: a hint, never a block.
            if let hint = ProviderRole.excessHint(appRole: Roles.current().role.rawValue, provider: "vercel", providerRole: info.role) { text += "\n" + hint }
            if let note = Self.hobbyNote(info.plan) { text += "\n" + note }
        }
        return text
    }

    /// The projects, and notes on what could not be read completely.
    func projects() async throws -> (list: [PhoneProject], notes: [String]) {
        var all: [JSON] = [], until: Int? = nil, notes: [String] = []
        repeat {
            let r = try await http.get(t("/v10/projects?limit=100" + (until.map { "&until=\($0)" } ?? ""))) as? JSON
            all += (r?["projects"] as? [JSON]) ?? []
            until = r?.int("pagination.next")
        } while until != nil && all.count < 1000
        if until != nil { notes.append(L("Only the first \(all.count) projects are shown.", "Nur die ersten \(all.count) Projekte werden gezeigt.")) }
        // The newest production attempt per project shows a build the project's target does not show yet.
        var deps: [JSON] = []
        do { deps = ((try await http.get(t("/v6/deployments?limit=100&target=production")) as? JSON)?["deployments"] as? [JSON]) ?? [] }
        catch { notes.append(L("Running builds unknown: \(explain(error))", "Laufende Builds unbekannt: \(explain(error))")) }
        // A build that runs behind the 100 newest production deploys (a busy team) is still found: running ones on their own.
        // A failure here costs nothing: the list above stands.
        if deps.count >= 100, let running = (try? await http.get(t("/v6/deployments?limit=100&target=production&state=BUILDING,QUEUED,INITIALIZING")) as? JSON)?["deployments"] as? [JSON] {
            deps += running
        }
        var latest: [String: JSON] = [:]
        for d in deps {
            guard let n = d.str("name") else { continue }
            if (latest[n]?.int("created") ?? -1) < (d.int("created") ?? 0) { latest[n] = d }
        }
        let list: [PhoneProject] = all.compactMap { p in
            guard let name = p.str("name"), let id = p.str("id") else { return nil }
            let prod = p[path: "targets.production"] as? JSON
            let meta = prod?["meta"] as? JSON
            var x = PhoneProject(provider: .vercel, id: id, name: name)
            x.owner = team
            // GitLab and Bitbucket projects: this app reads only GitHub, and deploys with a GitHub source.
            if let type = p.str("link.type"), type != "github" {
                x.otherHost = type == "gitlab" ? "GitLab" : type == "bitbucket" ? "Bitbucket" : type
            } else {
                // Turning auto-deploy off removes the Git link; the last deploy's meta still names the repo.
                let org = p.str("link.org") ?? meta?.str("githubCommitOrg") ?? meta?.str("githubOrg")
                let repo = p.str("link.repo") ?? meta?.str("githubCommitRepo") ?? meta?.str("githubRepo")
                x.repo = (org != nil && repo != nil) ? "\(org!)/\(repo!)" : nil
                x.repoId = p.int("link.repoId") ?? (meta?.str("githubCommitRepoId")).flatMap(Int.init) ?? meta?.int("githubCommitRepoId")
                x.branch = p.str("link.productionBranch") ?? meta?.str("githubCommitRef")
            }
            // Still linked, but "create deployments" off: a push builds nothing.
            x.autoDeploy = p[path: "link"] != nil && p.str("gitProviderOptions.createDeployments") != "disabled"
            x.rootDir = p.str("rootDirectory").flatMap { $0.isEmpty ? nil : $0 }
            x.liveId = prod?.str("id")
            x.liveSha = meta?.str("githubCommitSha")
            x.liveMsg = firstLine(meta?.str("githubCommitMessage"))
            // When it went live (ready), not when its build started; older answers carry only createdAt.
            x.liveAt = (prod?.int("readyAt") ?? prod?.int("ready") ?? prod?.int("createdAt")).map { Date(timeIntervalSince1970: Double($0) / 1000) }
            x.liveState = prod?.str("readyState")
            let domains = (prod?["alias"] as? [String] ?? []).filter { !$0.hasSuffix(".vercel.app") }
            x.domain = domains.first
            x.moreDomains = domains.count > 1 ? Array(domains.dropFirst()) : nil
            x.vercelDashboard = PhoneProject.vercelProjectPage(inspector: latest[name]?.str("inspectorUrl"))
            if let l = latest[name] {
                x.latestState = l.str("state"); x.latestId = l.str("uid")
                x.latestAt = l.int("created").map { Date(timeIntervalSince1970: Double($0) / 1000) }
            }
            // Big teams have more than 100 production deploys in the list: the project's own newest one then.
            else if let l = (p["latestDeployments"] as? [JSON])?.first(where: { $0.str("target") == "production" }) {
                x.latestState = l.str("readyState"); x.latestId = l.str("id") ?? l.str("uid")
                x.latestAt = (l.int("createdAt") ?? l.int("created")).map { Date(timeIntervalSince1970: Double($0) / 1000) }
            }
            x.deployable = x.repo != nil && x.branch != nil
            return x
        }
        return (list, notes)
    }

    /// The request body of a production deploy. The commit the person saw (`headSha`) is pinned, so a push that
    /// landed after the confirmation is not deployed unseen. Nil when the repo is not readable here.
    static func deployBody(_ p: PhoneProject) throws -> JSON {
        guard let repo = p.repo, let branch = p.branch else { throw APIError(status: 0, message: L("No repository is known for \(p.shownName).", "Für \(p.shownName) ist kein Repository bekannt.")) }
        var git: JSON = ["type": "github", "ref": branch]
        if let id = p.repoId { git["repoId"] = id } else {
            let parts = repo.split(separator: "/")
            guard parts.count >= 2 else { throw APIError(status: 0, message: L("The repository \"\(repo)\" of \(p.shownName) is not in the form owner/name.", "Das Repository \"\(repo)\" von \(p.shownName) hat nicht die Form owner/name.")) }
            git["org"] = String(parts[0]); git["repo"] = String(parts[1])
        }
        if let sha = p.headSha, !p.foreignRepo, !sha.isEmpty { git["sha"] = sha }
        return ["name": p.name, "project": p.name, "target": "production", "gitSource": git]
    }

    func deploy(_ p: PhoneProject) async throws -> String {
        let r = try await http.request("POST", t("/v13/deployments"), body: try Self.deployBody(p)) as? JSON
        guard let id = r?.str("id") else { throw APIError(status: 0, message: L("Vercel returned no deployment id.", "Vercel hat keine Deployment-ID geliefert.")) }
        return id
    }

    /// A finished preview, as promoting it needs to know it: its full commit, its repository and whether it may go.
    struct PreviewSource: Equatable {
        var sha: String?
        var message: String?
        /// "owner/name" the commit came from; nil when Vercel names none.
        var repo: String?
        var ready: Bool
        var production: Bool
    }

    static func previewSource(_ r: JSON?) -> PreviewSource {
        let org = r?.str("meta.githubCommitOrg") ?? r?.str("meta.githubOrg"), name = r?.str("meta.githubCommitRepo") ?? r?.str("meta.githubRepo")
        return PreviewSource(sha: r?.str("meta.githubCommitSha") ?? r?.str("gitSource.sha"), message: firstLine(r?.str("meta.githubCommitMessage")),
                             repo: (org != nil && name != nil) ? "\(org!)/\(name!)" : nil,
                             ready: (r?.str("readyState") ?? r?.str("status")) == "READY", production: r?.str("target") == "production")
    }

    func previewSource(_ id: String) async throws -> PreviewSource {
        Self.previewSource(try await http.get(t("/v13/deployments/\(id)")) as? JSON)
    }

    /// The request body of a promoted preview, as `vercel promote` sends it: Vercel builds the preview's source again
    /// with the production environment (a preview cannot be given the domains as it is).
    static func promoteBody(_ p: PhoneProject, preview: String) -> JSON {
        ["deploymentId": preview, "name": p.name, "target": "production", "meta": ["action": "promote"]]
    }

    func promote(_ p: PhoneProject, preview: String) async throws -> String {
        let r = try await http.request("POST", t("/v13/deployments"), body: Self.promoteBody(p, preview: preview)) as? JSON
        guard let id = r?.str("id") else { throw APIError(status: 0, message: L("Vercel returned no deployment id.", "Vercel hat keine Deployment-ID geliefert.")) }
        return id
    }

    /// A production deploy of this project created after `since`: the one a POST that timed out may have started.
    func recentDeploy(_ p: PhoneProject, since: Date) async throws -> String? {
        let list = ((try await http.get(t("/v6/deployments?projectId=\(p.id)&target=production&limit=3")) as? JSON)?["deployments"] as? [JSON]) ?? []
        let ms = Int(since.timeIntervalSince1970 * 1000) - 5000
        return list.first { ($0.int("created") ?? 0) >= ms }?.str("uid")
    }

    /// After an Instant Rollback Vercel stops giving new production deploys the domains until one is promoted.
    /// `readySubstate` of a READY deploy: STAGED (never had production traffic), ROLLING or PROMOTED; nil from older answers.
    func readySubstate(_ id: String) async throws -> String? {
        (try await http.get(t("/v13/deployments/\(id)")) as? JSON)?.str("readySubstate")
    }

    func status(_ id: String) async throws -> String {
        let r = try await http.get(t("/v13/deployments/\(id)")) as? JSON
        return r?.str("readyState") ?? r?.str("status") ?? "UNKNOWN"
    }

    /// Why Vercel blocked a deploy (BLOCKED), nil when it names no reason.
    func blockReason(_ id: String) async throws -> String? {
        let r = try await http.get(t("/v13/deployments/\(id)")) as? JSON
        return r?.str("readyStateReason") ?? r?.str("errorMessage")
    }

    func cancel(_ id: String) async throws {
        _ = try await http.request("PATCH", t("/v12/deployments/\(id)/cancel"))
    }

    /// The previous READY production deploy of a different commit (redeploys of the same commit are skipped, and so
    /// are builds Vercel says were never live: staged ones after an earlier rollback).
    /// Throws when the live deploy is unknown or not among the recent ones: guessing could roll back to the wrong one.
    func rollbackTarget(_ p: PhoneProject) async throws -> RollbackTarget? {
        guard let cur = try await productionId(p) else {
            throw APIError(status: 0, message: L("Vercel names no live deploy for \(p.shownName).", "Vercel nennt keinen Live-Deploy für \(p.shownName)."))
        }
        let list = ((try await http.get(t("/v6/deployments?projectId=\(p.id)&target=production&state=READY&limit=100")) as? JSON)?["deployments"] as? [JSON]) ?? []
        guard let i = list.firstIndex(where: { $0.str("uid") == cur }) else {
            throw APIError(status: 0, message: L("The live deploy of \(p.shownName) is not among the last \(list.count) ready deploys. Roll back in the Vercel dashboard.",
                                                 "Der Live-Deploy von \(p.shownName) ist nicht unter den letzten \(list.count) fertigen Deploys. Bitte im Vercel-Dashboard zurückrollen."))
        }
        let curSha = list[i].str("meta.githubCommitSha")
        guard let prev = list[(i + 1)...].first(where: { $0.str("meta.githubCommitSha") != curSha && $0["isRollbackCandidate"] as? Bool != false }), let id = prev.str("uid") else { return nil }
        return RollbackTarget(id: id, sha: prev.str("meta.githubCommitSha"), title: firstLine(prev.str("meta.githubCommitMessage")),
                              at: (prev.int("created") ?? prev.int("createdAt")).map { Date(timeIntervalSince1970: Double($0) / 1000) })
    }
    /// The newest production deploys, newest first.
    func history(_ p: PhoneProject, limit: Int = 15) async throws -> [DeployRecord] {
        // Both at once: which one is live does not depend on the list.
        async let live = productionId(p)
        let list = ((try await http.get(t("/v6/deployments?projectId=\(p.id)&target=production&limit=\(limit)")) as? JSON)?["deployments"] as? [JSON]) ?? []
        let cur = try? await live
        return list.compactMap { d in
            guard let id = d.str("uid") else { return nil }
            func ms(_ k: String) -> Date? { d.int(k).map { Date(timeIntervalSince1970: Double($0) / 1000) } }
            return DeployRecord(id: id, state: d.str("state") ?? d.str("readyState") ?? "UNKNOWN", at: ms("created"), finishedAt: ms("ready"),
                                sha: d.str("meta.githubCommitSha"), title: firstLine(d.str("meta.githubCommitMessage")), current: id == cur,
                                creator: d.str("creator.username"), inspector: d.str("inspectorUrl"))
        }
    }
    /// The newest preview of every branch, newest first, with its state: a broken or building one shows as such (read only).
    /// A custom environment (staging) has an entry of its own, so a newer preview of the same branch does not hide it.
    func previews(_ p: PhoneProject) async throws -> [PreviewDeploy] {
        let list = ((try await http.get(t("/v6/deployments?projectId=\(p.id)&limit=60")) as? JSON)?["deployments"] as? [JSON]) ?? []
        var seen = Set<String>()
        return list.compactMap { d in
            guard d.str("target") != "production", let id = d.str("uid"), let host = d.str("url"),
                  let url = URL(string: "https://" + host), url.host?.isEmpty == false else { return nil }
            let branch = d.str("meta.githubCommitRef") ?? ""
            let environment = d.str("customEnvironment.slug")
            guard seen.insert((environment ?? "") + "\n" + (branch.isEmpty ? id : branch)).inserted else { return nil }
            return PreviewDeploy(id: id, url: url, branch: LogMask.mask(branch) ?? "",
                                 title: firstLine(d.str("meta.githubCommitMessage")).flatMap { LogMask.mask($0) },
                                 at: d.int("created").map { Date(timeIntervalSince1970: Double($0) / 1000) },
                                 state: d.str("state") ?? d.str("readyState"), sha: d.str("meta.githubCommitSha").map { String($0.prefix(7)) },
                                 environment: environment.flatMap { LogMask.mask($0) })
        }
    }

    /// Time spent building since `since`, per project: every deploy (production and preview), from the start of
    /// the build to "ready". An estimate of build minutes, not a bill. Reads at most 10 pages of 100.
    /// With `before` only deploys before then (last month, for the comparison).
    func buildTime(since: Date, before: Date? = nil) async throws -> BuildUsage {
        var u = BuildUsage(), until: Int? = before.map { Int($0.timeIntervalSince1970 * 1000) }, pages = 0
        let from = Int(since.timeIntervalSince1970 * 1000)
        repeat {
            let r = try await http.get(t("/v6/deployments?limit=100&since=\(from)" + (until.map { "&until=\($0)" } ?? ""))) as? JSON
            for d in (r?["deployments"] as? [JSON]) ?? [] {
                guard let name = d.str("name"), let a = d.int("buildingAt"), let b = d.int("ready"), b > a else { continue }
                u.seconds[name, default: 0] += Double(b - a) / 1000
                u.builds += 1
                if let state = d.str("state") ?? d.str("readyState"), state == "ERROR" || state == "CANCELED" { u.failed += 1 }
            }
            until = r?.int("pagination.next")
            pages += 1
        } while until != nil && pages < 10
        u.partial = until != nil
        return u
    }

    /// The build output of one deploy, oldest line first (the same call as `deploys logs`). Not masked yet.
    func buildLog(_ id: String) async throws -> [String] {
        LogMask.vercelLines(try await http.get(t("/v3/deployments/\(id)/events?builds=1&direction=backward&limit=2000")))
    }
    /// The active Rolling Release in words; nil when none is active. The percentage is the current one while paused or
    /// shifting linearly, else the active stage's.
    static func rollingText(_ answer: Any?) -> String? {
        guard let r = (answer as? JSON)?["rollingRelease"] as? JSON else { return nil }
        return TeamDaily.rolling(percent: r.int("currentCanaryPercentage") ?? r.int("activeStage.targetPercentage"),
                                 stage: r.int("activeStage.index").map { $0 + 1 }, stages: (r["stages"] as? [JSON])?.count, state: r.str("state"))
    }
    /// An active Rolling Release: the words for it, and what advancing or aborting it needs.
    struct RollingRelease: Equatable {
        var text: String
        /// The deploy being rolled out.
        var canaryId: String?
        /// The deploy the other visitors still get: an abort goes back to it.
        var liveId: String?
        /// The stage a person may approve next; nil when Vercel advances by itself or none is left.
        var nextStage: Int?
        var nextPercent: Int?

        /// The same release at the same step: what was confirmed still holds (the percentage may move on its own).
        func sameStep(as o: RollingRelease) -> Bool { canaryId == o.canaryId && liveId == o.liveId && nextStage == o.nextStage }
    }
    static func rollingState(_ answer: Any?) -> RollingRelease? {
        guard let text = rollingText(answer), let r = (answer as? JSON)?["rollingRelease"] as? JSON else { return nil }
        var x = RollingRelease(text: text, canaryId: r.str("canaryDeployment.id"), liveId: r.str("currentDeployment.id"))
        if r.str("advancementType") == "manual-approval" {
            x.nextStage = r.int("nextStage.index")
            x.nextPercent = r.int("nextStage.targetPercentage")
        }
        return x
    }
    func rollingRelease(_ p: PhoneProject) async throws -> RollingRelease? {
        Self.rollingState(try await http.get(t("/v1/projects/\(p.id)/rolling-release?state=ACTIVE")))
    }
    /// Approves the next stage of a Rolling Release that waits for a person: more visitors get the new deploy.
    func advanceRolling(_ p: PhoneProject, canary: String, to stage: Int) async throws {
        _ = try await http.request("POST", t("/v1/projects/\(p.id)/rolling-release/approve-stage"),
                                   body: ["nextStageIndex": stage, "canaryDeploymentId": canary])
    }
    /// The commit of one deploy, for the team rules before an advance or an abort.
    func commit(of id: String) async throws -> (sha: String?, message: String?) {
        let r = try await http.get(t("/v13/deployments/\(id)")) as? JSON
        return (r?.str("meta.githubCommitSha") ?? r?.str("gitSource.sha"), firstLine(r?.str("meta.githubCommitMessage")))
    }
    /// The deploy that has the production domains now.
    func productionId(_ p: PhoneProject) async throws -> String? {
        (try await http.get(t("/v9/projects/\(p.id)")) as? JSON)?.str("targets.production.id")
    }
    func rollback(_ p: PhoneProject, to deployment: String) async throws {
        do { _ = try await http.request("POST", t("/v1/projects/\(p.id)/rollback/\(deployment)")) }
        catch let e as APIError where e.status == 402 || (e.status == 403 && e.message.localizedCaseInsensitiveContains("plan")) {
            // The Hobby plan can only go back to the deploy right before the current one.
            throw APIError(status: 0, message: L("Vercel's Hobby plan allows rolling back only to the deploy right before. Vercel said: \(e.message)",
                                                 "Der Hobby-Plan von Vercel erlaubt nur das Zurückrollen auf den direkt vorigen Deploy. Vercel sagt: \(e.message)"))
        }
    }
}
