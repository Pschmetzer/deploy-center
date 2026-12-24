// Deploy Center — Bot pull requests (`deploys bot-prs`, lib/x-bot-prs.sh): the open Dependabot and Renovate pull
// requests of each project's repo, oldest first, with whether their checks pass. A card in Settings → Platforms; the
// green ones open in GitHub to merge there. Nothing is merged from here.

import SwiftUI

struct BotPRsReport: Decodable, Equatable {
    struct PR: Decodable, Equatable {
        let number: Int
        let title: String
        let bot: String
        let ageDays: Int?
        let draft: Bool
        let url: String?
        let ci: String
        let stale: Bool
    }
    struct Repo: Decodable, Equatable {
        let repo: String
        let open: Int
        let green: Int
        let prs: [PR]
    }
    let staleDays: Int
    let repos: [Repo]
    let open: Int
    let green: Int
    let failing: Int
    let stale: Int
    let unreadable: [String]

    /// What `deploys bot-prs --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> BotPRsReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(BotPRsReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if open == 0 { return L("No open Dependabot or Renovate pull request.", "Kein offener Dependabot- oder Renovate-Pull-Request.") }
        var s = open == 1 ? L("1 open bot pull request", "1 offener Bot-Pull-Request") : L("\(open) open bot pull requests", "\(open) offene Bot-Pull-Requests")
        if green > 0 { s += L(", \(green) green", ", \(green) grün") }
        if failing > 0 { s += L(", \(failing) failing", ", \(failing) rot") }
        if stale > 0 { s += L(", \(stale) older than \(staleDays) days", ", \(stale) älter als \(staleDays) Tage") }
        return s + "."
    }

    /// The state of one pull request's checks, in words. Pure.
    static func ci(_ p: PR) -> String {
        switch p.ci {
        case "green": return L("checks pass", "Checks grün")
        case "failing": return L("checks fail", "Checks rot")
        case "pending": return L("checks running", "Checks laufen")
        default: return L("no checks", "keine Checks")
        }
    }

    /// "#12 · 59 days · checks pass". Pure.
    static func line(_ p: PR) -> String {
        var parts = ["#\(p.number)"]
        if let d = p.ageDays { parts.append(d == 1 ? L("1 day", "1 Tag") : L("\(d) days", "\(d) Tage")) }
        parts.append(ci(p))
        if p.draft { parts.append(L("draft", "Entwurf")) }
        return parts.joined(separator: " · ")
    }
}

/// The repos a check could not read, under its findings; nothing when it read them all.
struct UnreadableRepos: View {
    let repos: [String]?
    var body: some View {
        if let u = repos, !u.isEmpty {
            Text(L("Not readable (no access): ", "Nicht lesbar (kein Zugriff): ") + u.map { Demo.mask($0) }.joined(separator: ", "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct BotPRsCard: View {
    @State private var report: BotPRsReport?
    @State private var checking = false
    @State private var failed: String?

    var body: some View {
        Section(L("Bot pull requests", "Bot-Pull-Requests")) {
            HStack {
                Text(report?.summary ?? L("The open Dependabot and Renovate pull requests of each project's repo, with their checks (reads them with gh).",
                                          "Die offenen Dependabot- und Renovate-Pull-Requests im Repo jedes Projekts, mit ihren Checks (liest sie mit gh)."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if let why = failed {
                CardFailure(text: L("Could not read the pull requests. In the terminal: deploys bot-prs", "Die Pull Requests ließen sich nicht lesen. Im Terminal: deploys bot-prs"), why: why) { await check() }
            }
            ForEach(report?.repos ?? [], id: \.repo) { r in
                VStack(alignment: .leading, spacing: 2) {
                    Text(Demo.mask(r.repo)).font(.callout)
                    ForEach(r.prs.prefix(5), id: \.number) { p in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(Demo.on ? Demo.mask(p.title) : p.title).font(.caption).lineLimit(1)
                                Text(BotPRsReport.line(p)).font(.caption2)
                                    .foregroundStyle(p.ci == "failing" || p.stale ? Color.warningText : Color.secondary)
                            }
                            Spacer()
                            if let s = p.url, let u = URL(string: s), !Demo.on { Link(L("Open", "Öffnen"), destination: u).font(.caption) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if r.prs.count > 5 {
                        Text(L("… \(r.prs.count - 5) more", "… \(r.prs.count - 5) weitere")).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            UnreadableRepos(repos: report?.unreadable)
        }
    }

    private func check() async {
        checking = true; failed = nil
        let a = await Tool.answer(["bot-prs", "--json"], timeout: 240)
        let r = BotPRsReport.parse(a.data)
        report = r; failed = r == nil ? a.why : nil; checking = false
    }
}
