// Deploy Center — Pull request size (`deploys pr-size`, lib/x-pr-size.sh): how big the pull requests behind the builds
// of the last 30 days were (S/M/L/XL by lines changed), and how often each size's builds failed. A card in the Costs
// sheet, next to the builds per pull request; it reads the journal through the CLI when the sheet opens. Reads only.

import SwiftUI

struct PRSizeReport: Decodable, Equatable {
    struct Size: Decodable, Equatable {
        let size: String
        let range: String
        let pullRequests: Int
        let builds: Int
        let failedBuilds: Int
        let failedPct: Int?
    }
    struct Verdict: Decodable, Equatable { let small: String; let big: String; let smallPct: Int; let bigPct: Int }
    let days: Int
    let pullRequests: Int
    let unknown: Int
    let sizes: [Size]
    let verdict: Verdict?

    /// What `deploys pr-size --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> PRSizeReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(PRSizeReport.self, from: data)
    }

    /// One size, one line: "XL · 1 PR · 67% of 3 builds failed". Pure.
    static func line(_ s: Size) -> String {
        let prs = s.pullRequests == 1 ? "1 PR" : "\(s.pullRequests) PRs"
        guard let pct = s.failedPct, s.builds > 0 else { return "\(s.size) · \(prs)" }
        return "\(s.size) · \(prs) · " + L("\(pct)% of \(s.builds) builds failed", "\(pct) % von \(s.builds) Builds fehlgeschlagen")
    }

    /// The finding, when the big ones fail more: "XL pull requests failed 67% of their builds, S ones 25%." Pure.
    var finding: String? {
        verdict.map { v in
            L("\(v.big) pull requests failed \(v.bigPct)% of their builds, \(v.small) ones \(v.smallPct)%.",
              "\(v.big)-Pull-Requests: \(v.bigPct) % ihrer Builds fehlgeschlagen, \(v.small): \(v.smallPct) %.")
        }
    }
}

struct PRSizeCard: View {
    @State private var report: PRSizeReport?

    var body: some View {
        if let r = report, r.pullRequests > 0 {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Pull request size", "Größe der Pull Requests")).font(.caption).foregroundStyle(.secondary)
                ForEach(r.sizes.filter { $0.pullRequests > 0 }, id: \.size) { s in
                    Text(PRSizeReport.line(s)).font(.caption).monospacedDigit().help(s.range)
                }
                if let f = r.finding { Text(f).font(.callout).foregroundStyle(Color.warningText) }
            }
            .accessibilityElement(children: .combine)
        } else {
            Color.clear.frame(height: 0).task { await load() }
        }
    }

    private func load() async {
        guard report == nil else { return }
        report = PRSizeReport.parse(try? await Tool.run(["pr-size", "--json", "--top", "0"], timeout: 120))
            ?? PRSizeReport(days: 30, pullRequests: 0, unknown: 0, sizes: [], verdict: nil)
    }
}
