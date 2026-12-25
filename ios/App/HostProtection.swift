// Deploy Center for iPhone — Settings › Policy in force › On the hosts: what the hosts themselves hold back (GitHub
// environments and deployments waiting for a review, Vercel's preview protection) and whether deploy-center.json can be
// trusted (branch without a review, changed in the last 24 hours). Reads only; the words are in EnvProtection.swift.

import SwiftUI

struct HostProtectionSection: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    /// nil: still reading. Lines the key may not read are left out, never shown as "none".
    @State private var found: (key: String, lines: [String], warnings: [String])?

    var body: some View {
        Section {
            if let f = found, f.key == project.key {
                ForEach(f.warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(Color.warningText) }
                ForEach(f.lines, id: \.self) { Text(verbatim: $0).font(.callout) }
                if f.lines.isEmpty && f.warnings.isEmpty { Text(L("Nothing could be read with this key.", "Mit diesem Schlüssel ließ sich nichts lesen.")).foregroundStyle(.secondary) }
            } else {
                ProgressView(L("Reading the hosts …", "Anbieter werden gelesen …"))
            }
        } header: {
            // The header stays while the rows change: the read runs once per project, not once per row.
            Text(L("On the hosts", "Bei den Anbietern")).task(id: project.key) { await load() }
        }
    }

    private func load() async {
        let p = project
        var lines: [String] = [], warnings: [String] = []
        if !store.demo {
            var privateRepo = false
            if let repo = p.repo, !p.foreignRepo, let token = store.token(.github) {
                let gh = GitHub(token: token)
                let facts = try? await gh.protection(repo, branch: nil)
                privateRepo = facts?.isPrivate ?? false
                lines += await gh.environments(repo)
                lines += await gh.waitingReviews(repo)
                if let commits = await gh.teamFileCommits(repo), !commits.isEmpty {
                    if let changed = EnvProtection.recentChange(commits, now: Date()) { warnings.append(changed) }
                    // Only when it is certain: no protection at all, or a classic rule that asks for no pull request.
                    if let f = facts, (!f.branchProtected && f.rules.isEmpty) || f.classic?.pullRequest == false,
                       let trust = EnvProtection.trustText(branch: f.defaultBranch, defaultBranch: f.defaultBranch, reviews: nil) { warnings.append(trust) }
                }
            }
            if p.provider == .vercel, let preview = await store.previewProtection(p) {
                if let text = EnvProtection.previewText(preview) { lines.append(text) }
                if let risk = EnvProtection.previewRisk(preview, privateRepo: privateRepo) { warnings.append(risk) }
            }
        }
        guard !Task.isCancelled else { return }
        found = (p.key, lines, warnings)
    }
}

extension GitHub {
    /// One line per environment of the repository.
    func environments(_ repo: String) async -> [String] {
        let r = (try? await http.get("/repos/\(repo)/environments")) as? JSON
        return (r?["environments"] as? [JSON] ?? []).compactMap { EnvProtection.environment($0).map(EnvProtection.text) }
    }

    /// Of the three newest deployments, those GitHub holds for a review.
    func waitingReviews(_ repo: String) async -> [String] {
        let list = (try? await http.get("/repos/\(repo)/deployments?per_page=3")) as? [JSON] ?? []
        var out: [String] = []
        for d in list {
            guard let id = d["id"] as? Int else { continue }
            let statuses = (try? await http.get("/repos/\(repo)/deployments/\(id)/statuses?per_page=1")) as? [JSON] ?? []
            if EnvProtection.waitingForReview(statuses: statuses) {
                let env = d.str("environment") ?? "?"
                out.append(L("Review pending: a deployment to \(env) waits.", "Review offen: Ein Deployment nach \(env) wartet."))
            }
        }
        return out
    }

    /// The newest commit of deploy-center.json; nil when not readable, empty without a file.
    func teamFileCommits(_ repo: String) async -> [JSON]? {
        (try? await http.get("/repos/\(repo)/commits?path=deploy-center.json&per_page=1")) as? [JSON]
    }
}

extension PhoneStore {
    /// Who may open this Vercel project's previews; nil when not readable.
    func previewProtection(_ p: PhoneProject) async -> EnvProtection.Preview? {
        guard let token = token(.vercel), let id = p.id.addingPercentEncoding(withAllowedCharacters: Vercel.idCharacters) else { return nil }
        let client = Vercel(token: token, team: p.owner)
        let r = (try? await client.http.get(client.t("/v9/projects/\(id)"))) as? JSON
        return r.map(EnvProtection.vercel)
    }
}
