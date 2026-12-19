// Deploy Center — Agents (`deploys agents`, lib/x-agents.sh): the Claude Code subagents (.claude/agents) of every repo,
// with model and whether each matches its template. A card in Settings → Platforms; "Open PR" adds a missing template
// or brings a changed one back to it, always as a pull request (never a push to main, never a merge or deploy).

import SwiftUI

struct RepoAgentsReport: Equatable {
    struct Agent: Decodable, Equatable {
        let name: String
        let model: String?
        let state: String
    }
    struct Repo: Decodable, Equatable {
        let repo: String
        let agents: [Agent]
        let missing: [String]
    }
    struct Template: Decodable, Equatable {
        let name: String
        let source: String
        let model: String?
    }
    let repos: [Repo]
    let templates: [Template]

    /// `deploys agents --json` and `deploys agents templates --json`; nil when either is not that. Pure.
    static func parse(_ repos: Data?, _ templates: Data?) -> RepoAgentsReport? {
        guard let repos, let templates,
              let r = try? JSONDecoder().decode([Repo].self, from: repos),
              let t = try? JSONDecoder().decode([Template].self, from: templates) else { return nil }
        return RepoAgentsReport(repos: r, templates: t)
    }

    /// The pull requests a repo could get: "install <name>" for a template it lacks, "update <name>" for one that
    /// differs from its template. Pure.
    func actions(_ r: Repo) -> [(verb: String, name: String)] {
        let have = Set(r.agents.map(\.name))
        let add = templates.map(\.name).filter { !have.contains($0) }.map { (verb: "install", name: $0) }
        let upd = r.agents.filter { $0.state == "changed" }.map { (verb: "update", name: $0.name) }
        return add + upd
    }

    /// Repos `deploys agents sync` would open a PR in: an agent differs from its template, or a recorded one is missing. Pure.
    var toMatch: Int {
        repos.filter { r in r.agents.contains { $0.state == "changed" && templates.map(\.name).contains($0.name) } || !r.missing.isEmpty }.count
    }

    /// "4 repos, 9 agents, 2 differ from their template." Pure.
    var summary: String {
        let n = repos.reduce(0) { $0 + $1.agents.count }
        let changed = repos.reduce(0) { $0 + $1.agents.filter { $0.state == "changed" }.count }
        var s = L("\(repos.count) repos, \(n) agents", "\(repos.count) Repos, \(n) Agenten")
        if changed > 0 { s += L(", \(changed) differ from their template", ", \(changed) weichen von der Vorlage ab") }
        return s + "."
    }

    /// "prepush-coach (haiku, same)". Pure.
    static func line(_ a: Agent) -> String {
        let state: String
        switch a.state {
        case "same": state = L("as template", "wie Vorlage")
        case "changed": state = L("differs from template", "weicht von Vorlage ab")
        default: state = L("own", "eigener")
        }
        return "\(a.name) (\(a.model ?? "–"), \(state))"
    }

    /// The pull request addresses in what `deploys agents install|update --yes` printed. Pure.
    static func prLinks(_ out: String) -> [URL] {
        out.split(separator: "\n").compactMap { l in
            guard let r = l.range(of: "https://") else { return nil }
            return URL(string: String(l[r.lowerBound...]).trimmingCharacters(in: .whitespaces))
        }
    }
}

struct RepoAgentsCard: View {
    @State private var report: RepoAgentsReport?
    @State private var checking = false
    @State private var failed = false
    @State private var asking: (repo: String, verb: String, name: String)?
    @State private var askingSync = false
    @State private var result: String?

    var body: some View {
        Section(L("Agents", "Agenten")) {
            HStack {
                Text(report?.summary ?? L("The Claude Code subagents (.claude/agents) of every repo, and pull requests that add or update one.",
                                          "Die Claude-Code-Subagenten (.claude/agents) jedes Repos, und Pull Requests, die einen hinzufügen oder angleichen."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
                if let n = report?.toMatch, n > 0 {
                    Button(L("Match all (\(n))", "Alle angleichen (\(n))")) { askingSync = true }.disabled(checking)
                }
            }
            if failed {
                Text(L("Could not read the agents. In the terminal: deploys agents", "Die Agenten ließen sich nicht lesen. Im Terminal: deploys agents"))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            if let result { Text(result).font(.caption).foregroundStyle(.secondary) }
            ForEach(report?.repos ?? [], id: \.repo) { r in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Demo.mask(r.repo)).font(.callout)
                        Text(r.agents.isEmpty ? L("no agents", "keine Agenten") : r.agents.map(RepoAgentsReport.line).joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary)
                        if !r.missing.isEmpty {
                            Text(L("PR open, not merged yet: ", "PR offen, noch nicht gemergt: ") + r.missing.joined(separator: ", "))
                                .font(.caption2).foregroundStyle(Color.warningText)
                        }
                    }
                    Spacer()
                    let acts = report?.actions(r) ?? []
                    if !acts.isEmpty {
                        Menu(L("Open PR", "PR öffnen")) {
                            ForEach(acts, id: \.name) { a in
                                Button((a.verb == "install" ? L("Add ", "Hinzufügen: ") : L("Match template: ", "An Vorlage angleichen: ")) + a.name) {
                                    asking = (r.repo, a.verb, a.name)
                                }
                            }
                        }
                        .fixedSize().disabled(checking)
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }
        .confirmationDialog(L("Open a pull request in \(asking?.repo ?? "") that does: \(asking?.verb ?? "") \(asking?.name ?? "")?",
                              "Pull Request in \(asking?.repo ?? "") öffnen: \(asking?.verb ?? "") \(asking?.name ?? "")?"),
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            Button(L("Open PR", "PR öffnen")) { if let a = asking { Task { await open(a) } } }
        } message: {
            Text(L("Nothing is merged or deployed.", "Es wird nichts gemergt oder deployt."))
        }
        .confirmationDialog(L("Open one pull request per repo that brings its agents back to the templates?",
                              "Je Repo einen Pull Request öffnen, der die Agenten an die Vorlagen angleicht?"), isPresented: $askingSync) {
            Button(L("Open PRs", "PRs öffnen")) { Task { await run(["agents", "sync", "--yes"]) } }
        } message: {
            Text(L("Nothing is merged or deployed.", "Es wird nichts gemergt oder deployt."))
        }
    }

    private func check() async {
        checking = true; failed = false
        async let r = try? Tool.run(["agents", "--json"], timeout: 120)
        async let t = try? Tool.run(["agents", "templates", "--json"], timeout: 30)
        let rep = RepoAgentsReport.parse(await r, await t)
        report = rep; failed = rep == nil; checking = false
    }

    private func open(_ a: (repo: String, verb: String, name: String)) async {
        await run(["agents", a.verb, a.repo, a.name, "--yes"])
    }

    private func run(_ args: [String]) async {
        checking = true
        let out = (try? await Tool.run(args, timeout: 600)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let links = RepoAgentsReport.prLinks(out)
        result = links.isEmpty ? L("No pull request was opened: ", "Kein Pull Request geöffnet: ") + out.trimmingCharacters(in: .whitespacesAndNewlines)
                               : L("Pull request opened.", "Pull Request geöffnet.")
        links.forEach { NSWorkspace.shared.open($0) }
        checking = false
        await check()
    }
}
