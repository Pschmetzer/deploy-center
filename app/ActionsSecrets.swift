// Deploy Center — GitHub Actions secrets to rotate (`deploys actions-secrets`, lib/x-actions-secrets.sh): repository
// secrets unchanged for a year or more, per repo. Names and dates only; GitHub never gives a value. In Settings →
// Platforms; "Check" runs the read (gh).

import SwiftUI

struct ActionsSecretsReport: Decodable, Equatable {
    struct Secret: Decodable, Equatable { let name: String; let updatedAt: String?; let days: Int? }
    struct Repo: Decodable, Equatable { let repo: String; let total: Int; let old: Int; let secrets: [Secret] }
    let days: Int
    let repos: [Repo]
    let old: Int
    let unreadable: [String]

    /// What `deploys actions-secrets --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> ActionsSecretsReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(ActionsSecretsReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        // No all-clear for repos nobody could look into.
        if old == 0 && !unreadable.isEmpty {
            return L("No old Actions secret found, but not every repo could be read (not readable: \(unreadable.count)).",
                     "Kein altes Actions-Secret gefunden, aber nicht alle Repos waren lesbar (nicht lesbar: \(unreadable.count)).")
        }
        switch old {
        case 0: return L("No Actions secret unchanged for \(days) days.", "Kein Actions-Secret ist seit \(days) Tagen unverändert.")
        case 1: return L("1 Actions secret unchanged for \(days) days or more.", "1 Actions-Secret ist seit \(days) Tagen oder länger unverändert.")
        default: return L("\(old) Actions secrets unchanged for \(days) days or more.", "\(old) Actions-Secrets sind seit \(days) Tagen oder länger unverändert.")
        }
    }

    /// "VERCEL_TOKEN · 912 days". Pure.
    static func line(_ s: Secret) -> String {
        s.name + " · " + (s.days.map { L("\($0) days", "\($0) Tage") } ?? L("date unknown", "Datum unbekannt"))
    }

    /// The repo's Actions secrets page. Pure.
    static func url(_ repo: String) -> URL? { GitHost(repo: repo) == .github ? URL(string: GitHost.web(repo) + "/settings/secrets/actions") : nil }
}

struct ActionsSecretsCard: View {
    @State private var report: ActionsSecretsReport?
    @State private var checking = false
    @State private var failed: String?

    var body: some View {
        Section(L("GitHub Actions secrets", "GitHub-Actions-Secrets")) {
            HStack {
                Text(report?.summary ?? L("Repository secrets not changed for a year (names and dates only, read with gh).",
                                          "Repository-Secrets, die ein Jahr nicht geändert wurden (nur Namen und Daten, per gh gelesen)."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if let why = failed {
                CardFailure(text: L("Could not read the secrets. In the terminal: deploys actions-secrets", "Die Secrets ließen sich nicht lesen. Im Terminal: deploys actions-secrets"), why: why) { await check() }
            }
            ForEach(report?.repos ?? [], id: \.repo) { r in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Demo.mask(r.repo)).font(.callout)
                        Text(r.secrets.prefix(4).map(ActionsSecretsReport.line).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let u = ActionsSecretsReport.url(r.repo), !Demo.on { Link(L("Open", "Öffnen"), destination: u).font(.caption) }
                }
                .accessibilityElement(children: .combine)
            }
            UnreadableRepos(repos: report?.unreadable)
        }
    }

    private func check() async {
        checking = true; failed = nil
        // --exit-zero: an old secret is an answer here, not a failure.
        let a = await Tool.answer(["actions-secrets", "--json", "--exit-zero"], timeout: 180)
        let r = ActionsSecretsReport.parse(a.data)
        report = r; failed = r == nil ? a.why : nil; checking = false
    }
}
