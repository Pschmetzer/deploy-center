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
    struct Suggestion: Decodable, Equatable {
        struct Item: Decodable, Equatable { let name: String; let why: String }
        let repo: String
        let suggest: [Item]
    }
    let repos: [Repo]
    let templates: [Template]
    var suggestions: [Suggestion] = []

    /// `deploys agents --json` and `deploys agents templates --json`; nil when either is not that. Pure.
    /// `deploys agents suggest --json` is optional: without it there are no suggestions.
    static func parse(_ repos: Data?, _ templates: Data?, _ suggest: Data? = nil) -> RepoAgentsReport? {
        guard let repos, let templates,
              let r = try? JSONDecoder().decode([Repo].self, from: repos),
              let t = try? JSONDecoder().decode([Template].self, from: templates) else { return nil }
        let s = suggest.flatMap { try? JSONDecoder().decode([Suggestion].self, from: $0) } ?? []
        return RepoAgentsReport(repos: r, templates: t, suggestions: s)
    }

    /// What `suggest` found for this repo. Pure.
    func suggested(_ r: Repo) -> [Suggestion.Item] { suggestions.first { $0.repo == r.repo }?.suggest ?? [] }

    /// The pull requests a repo could get: "install <name>" for a template it lacks, "update <name>" for one that
    /// differs from its template. Pure.
    func actions(_ r: Repo) -> [(verb: String, name: String)] {
        let have = Set(r.agents.map(\.name))
        let first = suggested(r).map(\.name)
        let add = (first + templates.map(\.name).filter { !first.contains($0) }).filter { !have.contains($0) }.map { (verb: "install", name: $0) }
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

    /// The question before a pull request is opened ("install" or "update" one agent). Pure.
    static func question(_ repo: String, _ verb: String, _ name: String, demo: Bool = Demo.on) -> String {
        let r = demo ? Demo.standIn(repo) : repo
        return verb == "install" ? L("Open a pull request in \(r) that adds \(name)?", "Pull Request in \(r) öffnen, der \(name) hinzufügt?")
            : L("Open a pull request in \(r) that brings \(name) back to its template?", "Pull Request in \(r) öffnen, der \(name) an die Vorlage angleicht?")
    }

    /// The pull request addresses in what `deploys agents install|update --yes` printed. Pure.
    static func prLinks(_ out: String) -> [URL] {
        out.split(separator: "\n").compactMap { l in
            guard let r = l.range(of: "https://") else { return nil }
            return URL(string: String(l[r.lowerBound...]).trimmingCharacters(in: .whitespaces))
        }
    }

    /// What the window says after a run that opens pull requests. `error`: why the run failed, nil when it did not. Pure.
    static func resultText(_ out: String, error: String?) -> String {
        let said = LogTools.maskSecrets(out.trimmingCharacters(in: .whitespacesAndNewlines))
        if prLinks(out).isEmpty {
            return L("No pull request was opened: ", "Kein Pull Request geöffnet: ") + (said.isEmpty ? error ?? "" : said)
        }
        return error == nil ? L("Pull request opened.", "Pull Request geöffnet.")
                            : L("Pull request opened, but not everything worked:", "Pull Request geöffnet, aber nicht alles hat geklappt:") + "\n" + said
    }
}

struct AgentRuns: Decodable, Equatable {
    struct Run: Decodable, Equatable {
        let at: String
        let repo: String
        let agent: String
        let model: String?
        let usd: Double?
        let result: String?
    }
    struct PerAgent: Decodable, Equatable { let agent: String; let runs: Int; let usd: Double }
    let days: Int
    let count: Int
    let usd: Double
    let byAgent: [PerAgent]
    let runs: [Run]

    /// What `deploys agents runs --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> AgentRuns? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(AgentRuns.self, from: data)
    }

    /// "12 runs in 7 days, about $0.42 at API prices." Pure.
    var summary: String {
        let d = String(format: "%.2f", usd)
        return L("\(count) runs in \(days) days, about $\(d) at API prices.", "\(count) Läufe in \(days) Tagen, etwa $\(d) zu API-Preisen.")
    }

    /// "12-19 13:00 · acme/shop · prepush-coach · $0.02". Pure.
    static func line(_ r: Run) -> String {
        var parts = [String(r.at.dropFirst(5).prefix(11)).replacingOccurrences(of: "T", with: " "), r.repo, r.agent]
        if let u = r.usd { parts.append(String(format: "$%.2f", u)) }
        return parts.joined(separator: " · ")
    }
}

struct RepoAgentsCard: View {
    @State private var report: RepoAgentsReport?
    @State private var checking = false
    @State private var failed: String?
    @State private var asking: (repo: String, verb: String, name: String)?
    @State private var askingSync = false
    @State private var askingLearn = false
    @State private var runs: AgentRuns?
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
                if report != nil {
                    Button(L("Learn", "Lernen")) { askingLearn = true }.disabled(checking)
                        .help(L("From the build fixes merged in each repo, write .claude/rules/build-lessons.md as a pull request.",
                                "Schreibt aus den gemergten Build-Fixes jedes Repos .claude/rules/build-lessons.md als Pull Request."))
                }
                if let n = report?.toMatch, n > 0 {
                    Button(L("Match all (\(n))", "Alle angleichen (\(n))")) { askingSync = true }.disabled(checking)
                }
            }
            if let why = failed {
                CardFailure(text: L("Could not read the agents. In the terminal: deploys agents", "Die Agenten ließen sich nicht lesen. Im Terminal: deploys agents"), why: why) { await check() }
            }
            if let result { Text(result).font(.caption).foregroundStyle(.secondary) }
            if let runs, runs.count > 0 {
                VStack(alignment: .leading, spacing: 1) {
                    Text(runs.summary).font(.callout)
                    ForEach(Array(runs.runs.prefix(5).enumerated()), id: \.offset) { _, r in
                        Text(Demo.on ? Demo.mask(AgentRuns.line(r)) : AgentRuns.line(r)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(report?.repos ?? [], id: \.repo) { r in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Demo.mask(r.repo)).font(.callout)
                        Text(r.agents.isEmpty ? L("no agents", "keine Agenten") : r.agents.map(RepoAgentsReport.line).joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary)
                        let sug = report?.suggested(r) ?? []
                        if !sug.isEmpty {
                            Text(L("Suggested: ", "Vorschlag: ") + sug.map { "\($0.name) (\($0.why))" }.joined(separator: ", "))
                                .font(.caption2).foregroundStyle(Color.accentColor)
                        }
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
        .confirmationDialog(asking.map { RepoAgentsReport.question($0.repo, $0.verb, $0.name) } ?? "",
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            Button(L("Open PR", "PR öffnen")) { if let a = asking { Task { await open(a) } } }
        } message: {
            Text(L("Nothing is merged or deployed.", "Es wird nichts gemergt oder deployt."))
        }
        .confirmationDialog(L("Open a pull request in every repo whose build lessons changed (.claude/rules/build-lessons.md)?",
                              "In jedem Repo, dessen Build-Lektionen sich geändert haben, einen Pull Request öffnen (.claude/rules/build-lessons.md)?"), isPresented: $askingLearn) {
            Button(L("Open PRs", "PRs öffnen")) { Task { await run(["agents", "learn", "--all", "--yes"]) } }
        } message: {
            Text(L("Only repos with at least two build fixes in 30 days. Nothing is merged or deployed.", "Nur Repos mit mindestens zwei Build-Fixes in 30 Tagen. Es wird nichts gemergt oder deployt."))
        }
        .confirmationDialog(L("Open one pull request per repo that brings its agents back to the templates?",
                              "Je Repo einen Pull Request öffnen, der die Agenten an die Vorlagen angleicht?"), isPresented: $askingSync) {
            Button(L("Open PRs", "PRs öffnen")) { Task { await run(["agents", "sync", "--yes"]) } }
        } message: {
            Text(L("Nothing is merged or deployed.", "Es wird nichts gemergt oder deployt."))
        }
    }

    private func check() async {
        checking = true; failed = nil
        async let r = Tool.answer(["agents", "--json"], timeout: 120)
        async let t = try? Tool.run(["agents", "templates", "--json"], timeout: 30)
        async let sg = try? Tool.run(["agents", "suggest", "--json"], timeout: 120)
        async let ru = try? Tool.run(["agents", "runs", "--json"], timeout: 30)
        runs = AgentRuns.parse(await ru)
        let a = await r
        let rep = RepoAgentsReport.parse(a.data, await t, await sg)
        report = rep; failed = rep == nil ? a.why : nil; checking = false
    }

    private func open(_ a: (repo: String, verb: String, name: String)) async {
        await run(["agents", a.verb, a.repo, a.name, "--yes"])
    }

    private func run(_ args: [String]) async {
        checking = true
        var printed = Data(), error: String?
        do { printed = try await Tool.run(args, timeout: 600) }
        catch let e {
            // A run over several repos fails when one of them did: what it opened before is still on stdout.
            printed = (e as? ToolError)?.output ?? Data()
            error = LogTools.maskSecrets((e as? ToolError)?.message ?? e.localizedDescription)
        }
        let out = String(decoding: printed, as: UTF8.self)
        result = Demo.text(RepoAgentsReport.resultText(out, error: error), words: Demo.words(repos: report?.repos.map(\.repo) ?? []))
        RepoAgentsReport.prLinks(out).forEach { NSWorkspace.shared.open($0) }
        checking = false
        await check()
    }
}
