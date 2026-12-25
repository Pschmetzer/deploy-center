// Deploy Center — Security alerts (`deploys vulns`, lib/x-vulns.sh): the open Dependabot alerts of each project's
// GitHub repo, worst first. In Settings → Platforms; "Check" runs the read (gh). Nothing is dismissed from here.

import SwiftUI

struct VulnsReport: Decodable, Equatable {
    struct Counts: Decodable, Equatable { let critical: Int; let high: Int; let medium: Int; let low: Int }
    struct Repo: Decodable, Equatable {
        let repo: String
        let projects: [String]
        let open: Int
        let counts: Counts
        let worst: String
        let exploited: Int?
        let oldestDays: Int?
    }
    let min: String
    let repos: [Repo]
    let open: Int
    let unreadable: [String]

    /// What `deploys vulns --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> VulnsReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(VulnsReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        switch open {
        case 0: return L("No open security alert in the projects' repos.", "Keine offene Sicherheitswarnung in den Repos der Projekte.")
        case 1: return L("1 open security alert.", "1 offene Sicherheitswarnung.")
        default: return L("\(open) open security alerts in " + plural(repos.count, "repo", "repos") + ".", "\(open) offene Sicherheitswarnungen in " + plural(repos.count, "Repo", "Repos") + ".")
        }
    }

    /// "1 critical, 2 high" for one repo. Pure.
    static func counts(_ c: Counts) -> String {
        var parts: [String] = []
        if c.critical > 0 { parts.append(L("\(c.critical) critical", "\(c.critical) kritisch")) }
        if c.high > 0 { parts.append(L("\(c.high) high", "\(c.high) hoch")) }
        if c.medium > 0 { parts.append(L("\(c.medium) medium", "\(c.medium) mittel")) }
        if c.low > 0 { parts.append(L("\(c.low) low", "\(c.low) niedrig")) }
        return parts.joined(separator: ", ")
    }

    /// The counts, with the alerts that are being exploited (CISA's catalog) in front. Pure.
    static func line(_ r: Repo) -> String {
        guard let n = r.exploited, n > 0 else { return counts(r.counts) }
        return L("\(n) being exploited", "\(n) wird ausgenutzt") + " · " + counts(r.counts)
    }

    /// The repo's Dependabot page. Pure.
    static func url(_ repo: String) -> URL? { GitHost(repo: repo) == .github ? URL(string: GitHost.web(repo) + "/security/dependabot") : nil }
}

struct VulnsCard: View {
    @State private var report: VulnsReport?
    @State private var checking = false
    @State private var failed: String?

    var body: some View {
        Section(L("Security alerts", "Sicherheitswarnungen")) {
            HStack {
                Text(report?.summary ?? L("The open Dependabot alerts of each project's repo, worst first (reads them with gh).",
                                          "Die offenen Dependabot-Warnungen im Repo jedes Projekts, schlimmste zuerst (liest sie mit gh)."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if let why = failed {
                CardFailure(text: L("Could not read the alerts. In the terminal: deploys vulns", "Die Warnungen ließen sich nicht lesen. Im Terminal: deploys vulns"), why: why) { await check() }
            }
            ForEach(report?.repos ?? [], id: \.repo) { r in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Demo.mask(r.repo)).font(.callout)
                        Text(VulnsReport.line(r)).font(.caption)
                            .foregroundStyle(r.counts.critical + r.counts.high > 0 || (r.exploited ?? 0) > 0 ? Color.warningText : Color.secondary)
                    }
                    Spacer()
                    if let u = VulnsReport.url(r.repo), !Demo.on { Link(L("Open", "Öffnen"), destination: u).font(.caption) }
                }
                .accessibilityElement(children: .combine)
            }
            if let u = report?.unreadable, !u.isEmpty {
                Text(L("Not readable (alerts off, or no access): ", "Nicht lesbar (Warnungen aus oder kein Zugriff): ") + u.map { Demo.mask($0) }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func check() async {
        checking = true; failed = nil
        // --exit-zero: "alerts are open" is an answer here, not a failure.
        let a = await Tool.answer(["vulns", "--json", "--exit-zero"], timeout: 180)
        let r = VulnsReport.parse(a.data)
        report = r; failed = r == nil ? a.why : nil; checking = false
    }
}
