// Deploy Center for iPhone — "Organisation hygiene" (Settings) and "Repository protection" (a project): read only, asked
// when the page is opened. What the key may not read says so.

import SwiftUI

private var notReadable: String { L("not readable with this key", "mit diesem Schlüssel nicht lesbar") }

struct OrgHygieneView: View {
    @ObservedObject var store: PhoneStore
    private struct Org { var result: OrgHygiene.Result; var apps: (all: Int, everyRepo: Int)? }
    @State private var orgs: [Org]?
    @State private var roles: [String: Int]?
    @State private var events: [ProviderAudit.Event] = []
    @State private var failed: [String] = []

    var body: some View {
        List {
            if store.demo {
                Text(L("Not in the demo.", "Nicht in der Demo."))
            } else if let orgs {
                ForEach(failed, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(Color.warningText) }
                ForEach(orgs, id: \.result.org) { section($0) }
                if let roles {
                    Section(L("Vercel team", "Vercel-Team")) {
                        Text(ProviderAccess.countText(roles))
                        if let many = ProviderAccess.tooManyOwners(roles) { Text(many).foregroundStyle(Color.warningText) }
                    }
                }
                if !events.isEmpty {
                    Section(L("Vercel events", "Vercel-Ereignisse")) {
                        ForEach(Array(events.enumerated()), id: \.offset) { _, e in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(NameMask.on ? ProviderAudit.word(ProviderAudit.kind(type: e.type, text: e.text)) : ProviderAudit.line(e))
                                    .foregroundStyle(ProviderAudit.securityRelevant(e) ? Color.warningText : Color.primary)
                                if let at = e.at { Text(at.formatted(.relative(presentation: .named).locale(appLocale))).font(.caption).foregroundStyle(.secondary) }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            } else {
                ProgressView(L("Reading", "Lädt"))
            }
        }
        .navigationTitle(L("Organisation hygiene", "Org-Hygiene"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func section(_ o: Org) -> some View {
        Section {
            ForEach(o.result.checks, id: \.id) { c in
                Label(c.detail, systemImage: c.ok == true ? "checkmark.circle" : c.ok == false ? "exclamationmark.triangle" : "questionmark.circle")
                    .foregroundStyle(c.ok == false ? Color.warningText : c.ok == true ? Color.primary : Color.secondary)
            }
            Label(o.apps.map { L("\($0.all) GitHub app(s) installed, \($0.everyRepo) with every repository",
                                 "\($0.all) GitHub-App(s) installiert, \($0.everyRepo) mit allen Repositories") }
                  ?? L("Installed apps: \(notReadable)", "Installierte Apps: \(notReadable)"), systemImage: "app.connected.to.app.below.fill")
        } header: {
            Text(o.result.score.map { "\(o.result.org) · \($0)/100" } ?? o.result.org)
        }
    }

    private func load() async {
        guard !store.demo else { return }
        var errors: [String] = [], found: [Org] = []
        let github = GitHub(token: store.token(.github) ?? "")
        do {
            for name in try await github.orgs() {
                found.append(Org(result: OrgHygiene.score(await github.orgFacts(name)), apps: await github.installedApps(name)))
            }
        } catch { errors.append("GitHub: " + error.localizedDescription) }
        if store.token(.vercel) != nil {
            do {
                let vercel = try await store.vercel()
                roles = try? await vercel.memberRoles()
                events = try await vercel.events()
            } catch { errors.append("Vercel: " + store.describe(error, .vercel)) }
        }
        failed = errors
        orgs = found
    }
}

struct RepoProtectionView: View {
    @ObservedObject var store: PhoneStore
    let p: PhoneProject
    private struct Line: Identifiable { let id: Int; let text: String; let warn: Bool }
    @State private var lines: [Line]?

    var body: some View {
        List {
            if let lines {
                ForEach(lines) { l in
                    Label(l.text, systemImage: l.warn ? "exclamationmark.triangle" : "info.circle").foregroundStyle(l.warn ? Color.warningText : Color.primary)
                }
            } else {
                ProgressView(L("Reading", "Lädt"))
            }
        }
        .navigationTitle(L("Repository protection", "Repository-Schutz"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard !store.demo, let repo = p.repo, !p.foreignRepo else {
            lines = [Line(id: 0, text: L("Only for a repository on GitHub, not in the demo.", "Nur für ein Repository auf GitHub, nicht in der Demo."), warn: false)]
            return
        }
        var out: [(String, Bool)] = []
        let github = GitHub(token: store.token(.github) ?? "")
        do {
            let facts = try await github.protection(repo, branch: p.branch)
            let v = BranchProtection.verdict(facts)
            out.append((BranchProtection.summary(v, repo: repo, branch: facts.defaultBranch), v.state != .ok))
            out += v.notes.map { ($0.text, true) }
        } catch { out.append((L("Branch protection: \(notReadable)", "Branch-Schutz: \(notReadable)"), false)) }
        if let keys = await github.deployKeys(repo) {
            // The hint speaks only of old or writing keys: the others are counted here.
            let count = keys.isEmpty ? L("No deploy keys.", "Keine Deploy-Schlüssel.")
                : L("\(keys.count) deploy key(s), the oldest \(keys.map(\.ageDays).max() ?? 0) days old.",
                    "\(keys.count) Deploy-Schlüssel, der älteste \(keys.map(\.ageDays).max() ?? 0) Tage alt.")
            out.append((ProviderAccess.deployKeyHint(keys) ?? count, keys.contains { !$0.readOnly }))
        } else { out.append((L("Deploy keys: \(notReadable)", "Deploy-Schlüssel: \(notReadable)"), false)) }
        if let hosts = await github.webhookHosts(repo) {
            let allowed = DeployGate.rules(await store.policyInput(p)).extras.directory.allowedWebhookHosts
            let foreign = ProviderAccess.foreignHosts(hosts, allowed: allowed)
            let all = Set(hosts).sorted().joined(separator: ", ")
            out.append((hosts.isEmpty ? L("No webhooks.", "Keine Webhooks.")
                        : L("\(hosts.count) webhook(s) to \(all)", "\(hosts.count) Webhook(s) an \(all)"), false))
            if !foreign.isEmpty {
                let list = foreign.joined(separator: ", ")
                out.append((L("Hosts the team file does not allow: \(list)", "Hosts, die die Teamdatei nicht erlaubt: \(list)"), true))
            }
        } else { out.append((L("Webhooks: \(notReadable)", "Webhooks: \(notReadable)"), false)) }
        let waiting = (p.pendingInfo?.commits ?? []).compactMap { c in c.login.map { ["author": ["login": $0]] } }
        if !waiting.isEmpty, let owner = repo.split(separator: "/").first,
           let outside = ProviderAccess.outsideAuthors(waiting, members: await github.memberLogins(String(owner))), outside > 0 {
            out.append((L("\(outside) author(s) of waiting commits are not members of \(String(owner)).",
                          "\(outside) Autor(en) wartender Commits sind nicht Mitglied von \(String(owner))."), true))
        }
        lines = out.enumerated().map { Line(id: $0.offset, text: $0.element.0, warn: $0.element.1) }
    }
}
