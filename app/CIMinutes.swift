// Deploy Center — GitHub Actions minutes (`deploys ci-minutes`, lib/x-ci-minutes.sh): how long Actions ran for the
// projects' repos in the last 30 days, per repo, the most first. In the Costs sheet; "Check" runs the read (gh).

import SwiftUI

struct CIMinutesReport: Decodable, Equatable {
    struct Workflow: Decodable, Equatable { let name: String; let runs: Int; let minutes: Int }
    struct Repo: Decodable, Equatable {
        let repo: String
        let runs: Int
        let failed: Int
        let minutes: Int
        let workflows: [Workflow]
    }
    let days: Int
    let repos: [Repo]
    let minutes: Int
    let runs: Int

    /// What `deploys ci-minutes --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> CIMinutesReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(CIMinutesReport.self, from: data)
    }

    /// "309 min in 105 runs, last 30 days". Pure.
    var headline: String {
        L("\(minutes) min in \(runs) runs, last \(days) days", "\(minutes) Min. in \(runs) Läufen, letzte \(days) Tage")
    }

    /// The workflow that ran longest in a repo: "E2E 30 min". Pure.
    static func top(_ r: Repo) -> String? {
        r.workflows.first.map { L("\($0.name): \($0.minutes) min", "\($0.name): \($0.minutes) Min.") }
    }
}

struct CIMinutesCard: View {
    @State private var report: CIMinutesReport?
    @State private var checking = false
    @State private var failed: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(L("GitHub Actions minutes", "GitHub-Actions-Minuten")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.controlSize(.small).disabled(checking)
            }
            if let r = report {
                Text(r.headline).font(.callout)
                ForEach(r.repos.prefix(5), id: \.repo) { p in
                    HStack {
                        Text(Demo.mask(p.repo)).lineLimit(1)
                        if let t = CIMinutesReport.top(p) { Text(t).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer()
                        Text(L("\(p.minutes) min", "\(p.minutes) Min.")).monospacedDigit()
                    }
                    .font(.caption)
                    .help(L("\(p.runs) runs, \(p.failed) of them failed", "\(p.runs) Läufe, davon \(p.failed) fehlgeschlagen"))
                }
                Text(L("Start to end of each run, rounded up: an estimate, not the bill.", "Start bis Ende jedes Laufs, aufgerundet: eine Schätzung, nicht die Rechnung."))
                    .font(.caption2).foregroundStyle(.secondary)
            } else if let why = failed {
                CardFailure(text: L("Could not read the runs. In the terminal: deploys ci-minutes", "Die Läufe ließen sich nicht lesen. Im Terminal: deploys ci-minutes"), why: why) { await check() }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func check() async {
        checking = true; failed = nil
        let a = await Tool.answer(["ci-minutes", "--json"], timeout: 240)
        let r = CIMinutesReport.parse(a.data)
        report = r; failed = r == nil ? a.why : nil; checking = false
    }
}
