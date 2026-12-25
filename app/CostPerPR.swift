// Deploy Center — Cost per pull request (`deploys cost-per-pr`, lib/x-cost-per-pr.sh): the build minutes (and, with
// a price of a build minute set, the dollars) behind each pull request of the last 30 days, the dearest first. A card
// in the Costs sheet; it reads the journal through the CLI when the sheet opens. Reads only.

import SwiftUI

struct CostPerPRReport: Decodable, Equatable {
    struct PR: Decodable, Equatable {
        let repo: String
        let number: Int
        let title: String
        let builds: Int
        let failedBuilds: Int
        let minutes: Double
        let usd: Double?

        /// Numbers repeat across repositories: the list's identity is both.
        var rowID: String { "\(repo)#\(number)" }
        /// The repository's name without its owner, masked in demo mode. Pure.
        func repoName(demo: Bool = Demo.on) -> String {
            let name = String(repo.split(separator: "/").last ?? Substring(repo))
            return demo ? Demo.mask(name) : name
        }
    }
    struct Per: Decodable, Equatable { let minutes: Double?; let usd: Double? }
    let days: Int
    let pullRequests: Int
    let minutes: Double
    let usd: Double?
    let perPullRequest: Per
    let list: [PR]

    /// What `deploys cost-per-pr --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> CostPerPRReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(CostPerPRReport.self, from: data)
    }

    /// "12.5 min · $0.10". Pure.
    static func amount(minutes: Double?, usd: Double?) -> String {
        let m = minutes.map { "\(uiNumber($0, digits: 0...1)) min" } ?? "–"
        return usd.map { m + " · " + uiMoney($0) } ?? m
    }

    /// The headline. Pure.
    var headline: String {
        L("\(pullRequests) pull requests, last \(days) days: ", "\(pullRequests) Pull Requests, letzte \(days) Tage: ")
            + Self.amount(minutes: minutes, usd: usd) + L(" · per pull request ", " · je Pull Request ")
            + Self.amount(minutes: perPullRequest.minutes, usd: perPullRequest.usd)
    }
}

struct CostPerPRCard: View {
    @State private var report: CostPerPRReport?

    var body: some View {
        if let r = report, r.pullRequests > 0 {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Builds per pull request", "Builds je Pull Request")).font(.caption).foregroundStyle(.secondary)
                Text(r.headline).font(.callout)
                ForEach(r.list.prefix(5), id: \.rowID) { p in
                    HStack {
                        Text("\(p.repoName())#\(p.number)").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                        Text(Demo.on ? Demo.mask(p.title) : p.title).lineLimit(1)
                        Spacer()
                        Text(CostPerPRReport.amount(minutes: p.minutes, usd: p.usd)).monospacedDigit()
                    }
                    .font(.caption)
                    .help(L("\(p.builds) builds, \(p.failedBuilds) of them failed", "\(p.builds) Builds, davon \(p.failedBuilds) fehlgeschlagen"))
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            Color.clear.frame(height: 0).task { await load() }
        }
    }

    private func load() async {
        guard report == nil else { return }
        report = CostPerPRReport.parse(try? await Tool.run(["cost-per-pr", "--json", "--top", "5"], timeout: 60))
            ?? CostPerPRReport(days: 30, pullRequests: 0, minutes: 0, usd: nil, perPullRequest: .init(minutes: nil, usd: nil), list: [])
    }
}
