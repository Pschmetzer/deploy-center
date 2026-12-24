// Deploy Center — Branch protection (`deploys branch-protection`, lib/x-branch-protection.sh): is the default branch of
// each project's repo protected (pull request, status checks, force push)? In Settings → Platforms; "Check" runs the
// read (gh). Nothing is changed on GitHub.

import SwiftUI

struct BranchProtectionReport: Decodable, Equatable {
    struct Repo: Decodable, Equatable {
        let repo: String
        let projects: [String]
        let `default`: String
        let `private`: Bool
        let protected: Bool
        let pullRequest: Bool?
        let statusChecks: Bool?
        let forcePushBlocked: Bool?
        let deletionBlocked: Bool?
        let state: String
        let notes: [String]
    }
    let repos: [Repo]
    let unprotected: Int
    let partial: Int
    let unreadable: [String]

    /// What `deploys branch-protection --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> BranchProtectionReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(BranchProtectionReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        // No all-clear for repos nobody could look into.
        if unprotected == 0 && !unreadable.isEmpty {
            return L("Repos checked: \(repos.count), not readable: \(unreadable.count).", "Repos geprüft: \(repos.count), nicht lesbar: \(unreadable.count).")
        }
        if repos.isEmpty { return L("No GitHub repo to check.", "Kein GitHub-Repo zum Prüfen.") }
        switch unprotected {
        case 0: return L("Every default branch is protected.", "Jeder Standard-Branch ist geschützt.")
        case 1: return L("1 default branch is unprotected.", "1 Standard-Branch ist ungeschützt.")
        default: return L("\(unprotected) default branches are unprotected.", "\(unprotected) Standard-Branches sind ungeschützt.")
        }
    }

    /// One note in plain words. Pure.
    static func note(_ n: String) -> String {
        switch n {
        case "no pull request required": return L("no pull request required", "kein Pull Request nötig")
        case "no status check required": return L("no status check required", "kein Status-Check nötig")
        case "force pushes allowed": return L("force pushes allowed", "Force-Pushes erlaubt")
        case "the branch can be deleted": return L("the branch can be deleted", "der Branch lässt sich löschen")
        default:
            if n.hasPrefix("pull request rule unknown") { return L("pull request rule unknown (admin only)", "Pull-Request-Regel unbekannt (nur für Admins)") }
            if n.hasPrefix("status checks unknown") { return L("status checks unknown (admin only)", "Status-Checks unbekannt (nur für Admins)") }
            if n.hasPrefix("force push rule unknown") { return L("force push rule unknown (admin only)", "Force-Push-Regel unbekannt (nur für Admins)") }
            if n.hasPrefix("deletion rule unknown") { return L("deletion rule unknown (admin only)", "Lösch-Regel unbekannt (nur für Admins)") }
            return n
        }
    }

    /// "main · unprotected" or "main · no pull request required, force pushes allowed". Pure.
    static func line(_ r: Repo) -> String {
        if r.state == "unprotected" { return r.default + " · " + L("unprotected", "ungeschützt") }
        if r.notes.isEmpty { return r.default + " · " + L("pull request and checks required", "Pull Request und Checks nötig") }
        return r.default + " · " + r.notes.map(note).joined(separator: ", ")
    }

    /// The repo's branch settings. Pure.
    static func url(_ repo: String) -> URL? { GitHost(repo: repo) == .github ? URL(string: GitHost.web(repo) + "/settings/branches") : nil }
}

struct BranchProtectionCard: View {
    @State private var report: BranchProtectionReport?
    @State private var checking = false
    @State private var failed: String?

    var body: some View {
        Section(L("Branch protection", "Branch-Schutz")) {
            HStack {
                Text(report?.summary ?? L("Is the branch production deploys from protected in each repo? (read with gh)",
                                          "Ist der Branch, von dem Produktion deployt, in jedem Repo geschützt? (per gh gelesen)"))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if let why = failed {
                CardFailure(text: L("Could not read the repos. In the terminal: deploys branch-protection", "Die Repos ließen sich nicht lesen. Im Terminal: deploys branch-protection"), why: why) { await check() }
            }
            ForEach((report?.repos ?? []).filter { $0.state != "ok" }, id: \.repo) { r in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Demo.mask(r.repo)).font(.callout)
                        Text(BranchProtectionReport.line(r)).font(.caption)
                            .foregroundStyle(r.state == "unprotected" ? Color.warningText : Color.secondary)
                    }
                    Spacer()
                    if let u = BranchProtectionReport.url(r.repo), !Demo.on { Link(L("Open", "Öffnen"), destination: u).font(.caption) }
                }
                .accessibilityElement(children: .combine)
            }
            UnreadableRepos(repos: report?.unreadable)
        }
    }

    private func check() async {
        checking = true; failed = nil
        let a = await Tool.answer(["branch-protection", "--json", "--exit-zero"], timeout: 180)
        let r = BranchProtectionReport.parse(a.data)
        report = r; failed = r == nil ? a.why : nil; checking = false
    }
}
