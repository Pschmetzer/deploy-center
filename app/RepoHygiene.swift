// Deploy Center — Repo hygiene (`deploys repo-hygiene`, lib/x-repo-hygiene.sh): README, LICENSE, SECURITY.md,
// CODEOWNERS, a Dependabot or Renovate config and a .gitignore in each project's repo. A card in Settings → Platforms;
// it reads through the CLI (gh) on a click. Reads only.

import SwiftUI

struct RepoHygieneReport: Decodable, Equatable {
    struct Missing: Decodable, Equatable { let key: String; let label: String }
    struct Repo: Decodable, Equatable {
        let repo: String
        let `private`: Bool
        let have: [String]
        let missing: [Missing]
        let checked: Int
    }
    let repos: [Repo]
    let complete: Int
    let archived: [String]
    let unreadable: [String]

    /// What `deploys repo-hygiene --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> RepoHygieneReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(RepoHygieneReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if repos.isEmpty { return L("No readable GitHub repo among the projects.", "Kein lesbares GitHub-Repo unter den Projekten.") }
        if complete == repos.count { return L("Every repo has all the files.", "Jedes Repo hat alle Dateien.") }
        return L("\(complete) of \(repos.count) repos complete.", "\(complete) von \(repos.count) Repos vollständig.")
    }

    /// A missing file, in the user's language. Pure.
    static func label(_ key: String) -> String {
        switch key {
        case "readme": return "README"
        case "license": return "LICENSE"
        case "security": return "SECURITY.md"
        case "codeowners": return "CODEOWNERS"
        case "updates": return L("Dependabot or Renovate config", "Dependabot- oder Renovate-Konfiguration")
        case "gitignore": return ".gitignore"
        default: return key
        }
    }

    /// "Missing: SECURITY.md, CODEOWNERS". Pure.
    static func line(_ r: Repo) -> String {
        L("Missing: ", "Fehlt: ") + r.missing.map { label($0.key) }.joined(separator: ", ")
    }

    static func url(_ repo: String) -> URL? { GitHost(repo: repo) == .github ? URL(string: GitHost.web(repo) + "/community") : nil }
}

struct RepoHygieneCard: View {
    @State private var report: RepoHygieneReport?
    @State private var checking = false
    @State private var failed: String?

    var body: some View {
        Section(L("Repo hygiene", "Repo-Hygiene")) {
            HStack {
                Text(report?.summary ?? L("README, LICENSE, SECURITY.md, CODEOWNERS, update config and .gitignore in each project's repo (read with gh).",
                                          "README, LICENSE, SECURITY.md, CODEOWNERS, Update-Konfiguration und .gitignore im Repo jedes Projekts (per gh gelesen)."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if let why = failed {
                CardFailure(text: L("Could not read the repos. In the terminal: deploys repo-hygiene", "Die Repos ließen sich nicht lesen. Im Terminal: deploys repo-hygiene"), why: why) { await check() }
            }
            ForEach((report?.repos ?? []).filter { !$0.missing.isEmpty }, id: \.repo) { r in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Demo.mask(r.repo)).font(.callout)
                        Text(RepoHygieneReport.line(r)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let u = RepoHygieneReport.url(r.repo), !Demo.on { Link(L("Open", "Öffnen"), destination: u).font(.caption) }
                }
                .accessibilityElement(children: .combine)
            }
            if let u = report?.unreadable, !u.isEmpty {
                Text(L("Not readable (no access): ", "Nicht lesbar (kein Zugriff): ") + u.map { Demo.mask($0) }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func check() async {
        checking = true; failed = nil
        let a = await Tool.answer(["repo-hygiene", "--json"], timeout: 240)
        let r = RepoHygieneReport.parse(a.data)
        report = r; failed = r == nil ? a.why : nil; checking = false
    }
}
