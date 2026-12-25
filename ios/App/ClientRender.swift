// Deploy Center for iPhone — The Render API client (split from Clients.swift).

import Foundation

// MARK: - Render

enum RenderAction: String, CaseIterable {
    case suspend, resume, restart
    var title: String {
        switch self {
        case .suspend: L("Pause the service …", "Dienst pausieren …")
        case .resume: L("Resume the service …", "Dienst fortsetzen …")
        case .restart: L("Restart the service …", "Dienst neu starten …")
        }
    }
    var icon: String { switch self { case .suspend: "pause.circle"; case .resume: "play.circle"; case .restart: "arrow.clockwise.circle" } }
    /// The button of the question, without the "…" of `title`.
    var verb: String {
        switch self {
        case .suspend: L("Pause the service", "Dienst pausieren")
        case .resume: L("Resume the service", "Dienst fortsetzen")
        case .restart: L("Restart the service", "Dienst neu starten")
        }
    }
    /// The question before it, naming the project.
    func confirmTitle(_ name: String) -> String {
        switch self {
        case .suspend: L("Pause \(name)?", "\(name) pausieren?")
        case .resume: L("Resume \(name)?", "\(name) fortsetzen?")
        case .restart: L("Restart \(name)?", "\(name) neu starten?")
        }
    }
    var done: String {
        switch self {
        case .suspend: L("paused", "pausiert")
        case .resume: L("resumed", "fortgesetzt")
        case .restart: L("restarting", "startet neu")
        }
    }
}

struct Render: Sendable {
    let http: HTTP
    init(key: String, session: URLSession = HTTP.defaultSession) {
        http = HTTP(base: "https://api.render.com/v1", token: key, session: session)
    }

    func whoami() async throws -> String {
        let owners = ((try await http.get("/owners?limit=20")) as? [JSON] ?? []).compactMap { $0.str("owner.name") }   // never the e-mail (1492)
        // The number of services too: a wrong account shows at once (IDEEN-74 ui 1245).
        let n = ((try? await http.get("/services?limit=100")) as? [JSON])?.count
        return L("Workspaces: ", "Workspaces: ") + (owners.isEmpty ? "–" : owners.joined(separator: ", "))
            + (n.map { " · " + plural($0, ("service", "Dienst"), ("services", "Dienste"), atLeast: $0 == 100) } ?? "")
    }

    /// The workspaces of the key (ideas 74 A9), to pick one per account.
    struct Owner: Equatable { var id: String; var name: String; var type: String? }
    static func ownerList(_ list: [JSON]?) -> [Owner] {
        (list ?? []).compactMap { o in
            guard let id = o.str("owner.id") else { return nil }
            return Owner(id: id, name: o.str("owner.name") ?? id, type: o.str("owner.type"))
        }
    }
    func owners() async throws -> [Owner] { Self.ownerList(try await http.get("/owners?limit=100") as? [JSON]) }

    /// The services, and notes on what could not be read completely.
    func projects() async throws -> (list: [PhoneProject], notes: [String]) {
        var all: [JSON] = [], cursor: String? = nil
        repeat {
            let c = cursor.map { "&cursor=" + ($0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0) } ?? ""
            let page = (try await http.get("/services?limit=100" + c) as? [JSON]) ?? []
            all += page.compactMap { $0["service"] as? JSON }
            cursor = page.count == 100 ? page.last?.str("cursor") : nil
        } while cursor != nil && all.count < 1000
        let notes = cursor != nil ? [L("Only the first \(all.count) services are shown.", "Nur die ersten \(all.count) Dienste werden gezeigt.")] : []
        let list = try await withThrowingTaskGroup(of: PhoneProject?.self) { g in
            var out: [PhoneProject] = [], running = 0
            for s in all {
                if running >= 4, let r = try await g.next() { if let r { out.append(r) }; running -= 1 }
                g.addTask { await self.service(s) }; running += 1
            }
            for try await r in g { if let r { out.append(r) } }
            return out
        }
        return (list, notes)
    }

    private func service(_ s: JSON) async -> PhoneProject? {
        guard let id = s.str("id"), let name = s.str("name") else { return nil }
        var x = PhoneProject(provider: .render, id: id, name: name)
        if let r = s.str("repo") { let ref = RepoRef.parse(r); x.repo = ref.github; x.otherHost = ref.otherHost }
        x.branch = s.str("branch")
        x.rootDir = s.str("rootDir").flatMap { $0.isEmpty ? nil : $0 }
        x.kind = s.str("type")
        x.owner = s.str("ownerId")
        x.paused = s.str("suspended") == "suspended"
        x.autoDeploy = (s.str("autoDeployTrigger").map { $0 != "off" }) ?? (s.str("autoDeploy") == "yes")
        x.domain = s.str("serviceDetails.url").map { $0.replacingOccurrences(of: "https://", with: "") }
        // Render builds from its own Git connection, so GitLab and Bitbucket services deploy too.
        // A cron job cannot be deployed: it runs the newest commit at its next schedule (as `deploys changed`).
        x.deployable = !x.paused && x.kind != "cron_job"
        // A paused service builds nothing: no read for it. Ten deploys hold the live one and the newest attempt.
        if x.paused { return x }
        // One read of the newest deploys per service. When it fails (a limit, a drop in the connection) the last good answer of
        // the last ten minutes stands in, so one bad call does not blank a row that was fine (IDEEN-12 C16).
        let deps: [JSON]
        do {
            var read = ((try await http.get("/services/\(id)/deploys?limit=10")) as? [JSON] ?? []).compactMap { $0["deploy"] as? JSON }
            // Ten failed or canceled tries in a row push the live deploy off the page: one longer read (as the CLI's 50).
            if read.count == 10, !read.contains(where: { $0.str("status") == "live" }) {
                read = ((try await http.get("/services/\(id)/deploys?limit=50")) as? [JSON] ?? []).compactMap { $0["deploy"] as? JSON }
            }
            deps = read
            RenderDeps.shared.set(id, deps)
        } catch {
            // The last good deploys keep the row useful, but the failed read is still said (the row is not "freshly read").
            x.fetchError = explain(error)
            guard let old = RenderDeps.shared.recent(id) else { return x }
            deps = old
        }
        if let n = deps.first {
            x.latestState = n.str("status"); x.latestId = n.str("id")
            x.latestAt = isoDate(n.str("createdAt"))
        }
        // The time of what is live, not of the newest attempt (that one may have failed).
        if let live = deps.first(where: { $0.str("status") == "live" }) {
            x.liveId = live.str("id"); x.liveSha = live.str("commit.id")
            x.liveAt = isoDate(live.str("finishedAt") ?? live.str("createdAt"))
            x.liveMsg = firstLine(live.str("commit.message"))
        }
        x.liveState = deps.first?.str("status")
        return x
    }

    /// The commit the person saw is pinned (`commitId`); without a known head Render builds the branch head.
    /// `clearCache`: build without Render's build cache ("Build without cache" when nothing is new).
    static func deployBody(_ p: PhoneProject, clearCache: Bool = false) -> JSON {
        var b = JSON()
        if let sha = p.headSha, !p.foreignRepo, !sha.isEmpty { b["commitId"] = sha }
        if clearCache { b["clearCache"] = "clear" }
        return b
    }
    func deploy(_ p: PhoneProject, clearCache: Bool = false) async throws -> String {
        let r = try await http.request("POST", "/services/\(p.id)/deploys", body: Self.deployBody(p, clearCache: clearCache)) as? JSON
        guard let id = r?.str("id") else { throw APIError(status: 0, message: L("Render returned no deploy id.", "Render hat keine Deploy-ID geliefert.")) }
        return id
    }
    func recentDeploy(_ p: PhoneProject, since: Date) async throws -> String? {
        let deps = ((try await http.get("/services/\(p.id)/deploys?limit=3")) as? [JSON] ?? []).compactMap { $0["deploy"] as? JSON }
        return deps.first { (isoDate($0.str("createdAt")) ?? .distantPast) >= since.addingTimeInterval(-5) }?.str("id")
    }
    func status(_ p: PhoneProject, _ id: String) async throws -> String {
        ((try await http.get("/services/\(p.id)/deploys/\(id)")) as? JSON)?.str("status") ?? "unknown"
    }
    func cancel(_ p: PhoneProject, _ id: String) async throws {
        _ = try await http.request("POST", "/services/\(p.id)/deploys/\(id)/cancel", body: JSON())
    }
    func rollbackTarget(_ p: PhoneProject) async throws -> RollbackTarget? {
        let deps = ((try await http.get("/services/\(p.id)/deploys?limit=100")) as? [JSON] ?? []).compactMap { $0["deploy"] as? JSON }
        guard let i = deps.firstIndex(where: { $0.str("status") == "live" }) else {
            throw APIError(status: 0, message: L("No live deploy of \(p.shownName) among the last \(deps.count). Roll back in the Render dashboard.",
                                                 "Kein Live-Deploy von \(p.shownName) unter den letzten \(deps.count). Bitte im Render-Dashboard zurückrollen."))
        }
        let cur = deps[i].str("commit.id")
        // Behind the oldest deploy of the live commit, as the CLI does: after a rollback the newer, broken one is no
        // way back. A service built from an image has no commit: any earlier deactivated deploy is one.
        let oldest = cur.flatMap { sha in deps.lastIndex { $0.str("commit.id") == sha } } ?? i
        guard let prev = deps[oldest...].first(where: { $0.str("status") == "deactivated" && (cur == nil || $0.str("commit.id") != cur) }),
              let id = prev.str("id") else { return nil }
        return RollbackTarget(id: id, sha: prev.str("commit.id"), title: firstLine(prev.str("commit.message")),
                              at: isoDate(prev.str("finishedAt") ?? prev.str("createdAt")))
    }
    func history(_ p: PhoneProject, limit: Int = 15) async throws -> [DeployRecord] {
        let deps = ((try await http.get("/services/\(p.id)/deploys?limit=\(limit)")) as? [JSON] ?? []).compactMap { $0["deploy"] as? JSON }
        return deps.compactMap { d in
            guard let id = d.str("id") else { return nil }
            let state = d.str("status") ?? "unknown"
            return DeployRecord(id: id, state: state, at: isoDate(d.str("createdAt")), finishedAt: isoDate(d.str("finishedAt")),
                                sha: d.str("commit.id"), title: firstLine(d.str("commit.message")), current: state == "live")
        }
    }
    /// The log of one deploy, oldest line first. Render's logs have no deploy filter: the deploy's
    /// own time window stands in for it (as in `deploys logs`). A failure after the build (pre_deploy_failed,
    /// update_failed) writes to the service's app log, not the build log: that one is read first. Not masked yet.
    func buildLog(_ p: PhoneProject, _ d: DeployRecord) async throws -> [String] {
        var owner = p.owner
        if owner == nil { owner = (try await http.get("/services/\(p.id)") as? JSON)?.str("ownerId") }
        guard let owner else { throw APIError(status: 0, message: L("Render did not name the workspace of \(p.shownName).", "Render hat den Workspace von \(p.shownName) nicht genannt.")) }
        func q(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
        let iso = ISO8601DateFormatter()
        let state = d.state.lowercased()
        if state == "pre_deploy_failed" || state == "update_failed" {
            var window = ""
            if let a = d.at { window = "&startTime=" + q(iso.string(from: a.addingTimeInterval(-5))) }
            if let f = d.finishedAt { window += "&endTime=" + q(iso.string(from: f.addingTimeInterval(5))) }
            // The running instance's lines can fill most of a page: up to ten pages, at most 200 lines kept.
            // After update_failed the new instance's own output (a crash) is the cause, so it stays.
            var app: [String] = []
            for _ in 0..<10 {
                guard let json = try? await http.get("/logs?ownerId=\(q(owner))&resource=\(q(p.id))&type=app&limit=100&direction=backward" + window) else { break }
                app = LogMask.renderLines(json, instanceLines: state == "update_failed") + app
                guard app.count < 200, let page = json as? JSON, page["hasMore"] as? Bool == true,
                      let from = page["nextStartTime"] as? String, let to = page["nextEndTime"] as? String else { break }
                let next = "&startTime=" + q(from) + "&endTime=" + q(to)
                if next == window { break }
                window = next
            }
            // Nothing there (or it could not be read): the build log, as for every other deploy.
            if !app.isEmpty { return Array(app.suffix(200)) }
        }
        let base = "/logs?ownerId=\(q(owner))&resource=\(q(p.id))&type=build&limit=200&direction=backward"
        var start = ""
        if let a = d.at { start = "&startTime=" + q(iso.string(from: a.addingTimeInterval(-5))) }
        var end = d.finishedAt.map { iso.string(from: $0.addingTimeInterval(5)) }
        // The newest 200 lines come first. A long build has its first error before them, and the tail then
        // shows only a later consequence: older pages are read (at most five) until a line says error.
        var lines: [String] = []
        for _ in 0..<5 {
            let json = try await http.get(base + start + (end.map { "&endTime=" + q($0) } ?? ""))
            lines = LogMask.renderLines(json) + lines
            guard let page = json as? JSON, page["hasMore"] as? Bool == true, let next = page["nextEndTime"] as? String, next != end else { break }
            if LogMask.hasErrorLine(lines) { break }
            end = next
        }
        return lines
    }
    /// Render's "Auto-Deploy": "off", or "commit" (On Commit) again. The same two values `deploys render off|on` sets.
    static func autoDeployBody(on: Bool) -> JSON { ["autoDeployTrigger": on ? "commit" : "off"] }
    func setAutoDeploy(_ p: PhoneProject, on: Bool) async throws {
        _ = try await http.request("PATCH", "/services/\(p.id)", body: Self.autoDeployBody(on: on))
    }
    /// Pause, resume or restart a service (Render's suspend, resume, restart).
    func service(_ p: PhoneProject, _ action: RenderAction) async throws {
        _ = try await http.request("POST", "/services/\(p.id)/\(action.rawValue)", body: JSON())
    }
    /// The rollback is a new deploy on Render: its id, to follow it.
    func rollback(_ p: PhoneProject, to deploy: String) async throws -> String? {
        (try await http.request("POST", "/services/\(p.id)/rollback", body: ["deployId": deploy]) as? JSON)?.str("id")
    }
    /// The commit of the deploy that is live now (a rollback builds a new deploy of an old commit).
    func liveCommit(_ p: PhoneProject) async throws -> String? {
        let deps = ((try await http.get("/services/\(p.id)/deploys?limit=10")) as? [JSON] ?? []).compactMap { $0["deploy"] as? JSON }
        return deps.first(where: { $0.str("status") == "live" })?.str("commit.id")
    }
}
