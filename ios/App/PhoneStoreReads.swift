// Deploy Center for iPhone — Read-only extras of the store (pull requests, previews, build time). They change nothing.

import Foundation

extension PhoneStore {
    func openPulls(_ p: PhoneProject) async throws -> [OpenPull] {
        if demo { return DemoData.pulls(p) }
        guard let repo = p.repo, let branch = p.branch, ManagedConfig.current.repoAllowed(repo) else { return [] }
        return try await GitHub(token: token(.github)).openPulls(repo: repo, branch: branch)
    }
    func previews(_ p: PhoneProject) async throws -> [PreviewDeploy] {
        if demo { return DemoData.previews() }
        return try await vercel().previews(p)
    }
    /// The signatures of the tags on the newest commit; the demo's are made up. A repository the MDM does not allow is not asked.
    func tagCheck(_ p: PhoneProject) async -> SupplyChain.TagCheck? {
        if demo { return .tags([.init(name: "v1.4.0", signature: .signed)]) }
        guard let repo = p.repo, let sha = p.headSha, ManagedConfig.current.repoAllowed(repo) else { return nil }
        return await GitHub(token: token(.github)).tags(repo: repo, sha: sha)
    }
    /// Reads the security alerts of the listed repositories for `is:vulnerable`: each repository once, again after 15 minutes.
    /// The demo and a repository the MDM does not allow are not asked.
    func loadAlerts() async {
        guard !demo else { return }
        let token = token(.github)
        for repo in Set(projects.compactMap(\.repo)).sorted() {
            if let at = alertsByRepo[repo]?.at, Date().timeIntervalSince(at) < 15 * 60 { continue }
            // A repository the MDM does not allow counts as not known, so the list does not wait for it.
            let a = ManagedConfig.current.repoAllowed(repo) ? await GitHub(token: token).alerts(repo: repo) : nil
            if Task.isCancelled { return }
            alertsByRepo[repo] = (a, Date())
        }
    }
    /// The open security alerts of the project's repository for its detail, read again after 15 minutes. nil: not known.
    func alerts(reading p: PhoneProject) async -> SupplyChain.Alerts? {
        guard !demo, !p.foreignRepo, let repo = p.repo, ManagedConfig.current.repoAllowed(repo) else { return nil }
        if let kept = alertsByRepo[repo], Date().timeIntervalSince(kept.at) < 15 * 60 { return kept.counts }
        let a = await GitHub(token: token(.github)).alerts(repo: repo)
        if !Task.isCancelled { alertsByRepo[repo] = (a, Date()) }
        return a
    }
    /// Whether the live build's release files are attested, for the detail. nil: nothing to say (also in the demo and
    /// for a repository the MDM does not allow).
    func attested(_ p: PhoneProject) async -> SupplyChain.Attested? {
        guard !demo, !p.foreignRepo, let repo = p.repo, let sha = p.liveSha, ManagedConfig.current.repoAllowed(repo) else { return nil }
        return await GitHub(token: token(.github)).attested(repo: repo, sha: sha)
    }
    /// "Rolling out: 25 % …" while a Vercel Rolling Release of the project is active. nil: none, not Vercel, the demo, or
    /// it could not be read (a plan without the feature): it is a hint, so no error is said.
    func rollingRelease(_ p: PhoneProject) async -> Vercel.RollingRelease? {
        guard !demo, p.provider == .vercel else { return nil }
        return try? await vercel().rollingRelease(p)
    }
    /// The links of the project's deploy-center.json (runbook, monitoring, incident tool, contact), checked against the MDM's
    /// allowedLinkHosts. Read once per repo, project folder and app run; nil without a repo or a file.
    func teamLinks(_ p: PhoneProject) async -> (links: TeamLinks.Links, file: TeamLinks.File)? {
        guard !demo, let repo = p.repo, ManagedConfig.current.repoAllowed(repo) else { return nil }
        let key = repo + "\n" + (p.rootDir ?? "")
        if let f = TeamLinkCache.files[key] { return f.map { ($0.links(for: p.name), $0) } }
        // Nothing is remembered after a failed read, so the next visit tries again.
        let data: Data?
        do { data = try await GitHub(token: token(.github)).teamFile(repo: repo, rootDirectory: p.rootDir) } catch { return nil }
        let f = data.map { TeamLinks.parse($0, allowedHosts: ManagedConfig.current.allowedLinkHosts) }
        TeamLinkCache.files[key] = .some(f)
        return f.map { ($0.links(for: p.name), $0) }
    }

    /// Starts an incident on a failed project: the last good deploy from its history, the time of the failure note.
    func startIncident(_ p: PhoneProject, providerOutage: Bool = false) async -> Incident {
        if let open = IncidentStore.openOne(for: p.key) { return open }
        let records = await history(p, quiet: true) ?? []
        let good = Incident.lastGood(records.map { .init(id: $0.id, state: $0.state, at: $0.at, current: $0.current, sha: $0.sha, title: $0.title) })
        let noteAt = NoteInbox.load().entries.first { $0.project == p.key && $0.kind == "failed" }?.at
        let chain = await teamLinks(p).map { $0.file.escalation(for: p.name) } ?? []
        let i = Incident.start(project: p.key, name: p.shownName, platform: p.provider.rawValue, failedAt: p.latestAt, noteAt: noteAt,
                               lastGood: good, providerOutage: providerOutage, chain: chain)
        var all = IncidentStore.all(); all.append(i); IncidentStore.save(all)
        AuditTrail.record(.init(at: i.startedAt, event: .incidentStarted, platform: p.provider.rawValue, name: p.shownName, detail: L("Incident started", "Vorfall gestartet")))
        return i
    }

    func endIncident(_ id: String, impact: String, cause: String) {
        IncidentStore.update(id) { $0.end(impact: impact, cause: cause) }
        if let i = IncidentStore.all().first(where: { $0.id == id }) {
            AuditTrail.record(.init(at: i.endedAt ?? Date(), event: .incidentEnded, platform: i.platform, name: i.name,
                                    detail: L("Incident ended after ", "Vorfall beendet nach ") + Incident.minutes(i.duration())))
        }
    }

    func buildTime(since: Date, before: Date? = nil) async throws -> BuildUsage {
        if demo { return before == nil ? DemoData.usage() : DemoData.usageLastMonth() }
        return try await vercel().buildTime(since: since, before: before)
    }
}
