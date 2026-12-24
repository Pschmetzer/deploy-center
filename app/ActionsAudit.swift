// Deploy Center — Actions audit (`deploys actions-audit`, lib/x-actions-audit.sh): risky patterns in the GitHub Actions
// workflows of your repos (write-all, pwn requests, script injection, unpinned actions). In Settings → Platforms;
// "Check" runs the read (gh). Nothing is changed.

import SwiftUI

struct ActionsAuditReport: Decodable, Equatable {
    struct Workflow: Decodable, Equatable { let file: String; let problems: [String]; let warnings: [String] }
    struct Repo: Decodable, Equatable { let repo: String; let workflows: [Workflow]; let problems: Int; let warnings: Int }
    let repos: [Repo]
    let problems: Int
    let warnings: Int
    let unreadable: [String]

    /// What `deploys actions-audit --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> ActionsAuditReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(ActionsAuditReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        // No all-clear for repos nobody could look into.
        if problems + warnings == 0 && !unreadable.isEmpty {
            return L("Repos checked: \(repos.count), not readable: \(unreadable.count).", "Repos geprüft: \(repos.count), nicht lesbar: \(unreadable.count).")
        }
        if repos.isEmpty { return L("No GitHub repo to check.", "Kein GitHub-Repo zum Prüfen.") }
        if problems + warnings == 0 { return L("No risky pattern in the workflows.", "Kein riskantes Muster in den Workflows.") }
        return L("\(problems) problems, \(warnings) warnings in the workflows.", "\(problems) Probleme, \(warnings) Warnungen in den Workflows.")
    }

    /// One finding in plain words. Pure.
    static func finding(_ f: String) -> String {
        if f == "permissions: write-all" { return L("the token may write everything (write-all)", "der Token darf alles schreiben (write-all)") }
        if f.hasPrefix("pull_request_target checks out") { return L("pull_request_target runs pull request code with the secrets", "pull_request_target führt Pull-Request-Code mit den Secrets aus") }
        if f.hasPrefix("untrusted ") { return L("event text in a run: script (shell injection)", "Event-Text in einem run:-Skript (Shell-Injection)") }
        if f.hasPrefix("no permissions:") { return L("no permissions: block", "kein permissions:-Block") }
        if f.hasSuffix(" is not pinned to a commit") { return L("\(f.dropLast(26)) not pinned", "\(f.dropLast(26)) nicht gepinnt") }
        return f
    }

    /// The workflows of a repo with findings, one line: "deploy.yml: …; ci.yml: …". Problems before warnings. Pure.
    static func line(_ r: Repo) -> String {
        r.workflows.filter { !$0.problems.isEmpty || !$0.warnings.isEmpty }
            .map { w in w.file + ": " + Array(Set((w.problems + w.warnings).map(finding))).sorted().joined(separator: ", ") }
            .joined(separator: "; ")
    }

    /// The repo's workflows folder on GitHub. Pure.
    static func url(_ repo: String) -> URL? { GitHost(repo: repo) == .github ? URL(string: GitHost.web(repo) + "/tree/HEAD/.github/workflows") : nil }
}

struct ActionsAuditCard: View {
    @State private var report: ActionsAuditReport?
    @State private var checking = false
    @State private var failed: String?

    var body: some View {
        Section(L("GitHub Actions workflows", "GitHub-Actions-Workflows")) {
            HStack {
                Text(report?.summary ?? L("Risky patterns in the workflows: write-all, pwn requests, script injection, unpinned actions (read with gh).",
                                          "Riskante Muster in den Workflows: write-all, Pwn-Requests, Skript-Injection, ungepinnte Actions (per gh gelesen)."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if let why = failed {
                CardFailure(text: L("Could not read the workflows. In the terminal: deploys actions-audit", "Die Workflows ließen sich nicht lesen. Im Terminal: deploys actions-audit"), why: why) { await check() }
            }
            ForEach((report?.repos ?? []).filter { $0.problems + $0.warnings > 0 }, id: \.repo) { r in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Demo.mask(r.repo)).font(.callout)
                        Text(ActionsAuditReport.line(r)).font(.caption).foregroundStyle(r.problems > 0 ? Color.warningText : Color.secondary)
                    }
                    Spacer()
                    if let u = ActionsAuditReport.url(r.repo), !Demo.on { Link(L("Open", "Öffnen"), destination: u).font(.caption) }
                }
                .accessibilityElement(children: .combine)
            }
            UnreadableRepos(repos: report?.unreadable)
        }
    }

    private func check() async {
        checking = true; failed = nil
        let a = await Tool.answer(["actions-audit", "--json", "--exit-zero"], timeout: 240)
        let r = ActionsAuditReport.parse(a.data)
        report = r; failed = r == nil ? a.why : nil; checking = false
    }
}
