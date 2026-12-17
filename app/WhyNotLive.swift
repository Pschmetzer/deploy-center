// Deploy Center — "Why is this not live?" in a project's details: the checks of `deploys why <project> --offline --json`
// (lib/x-why.sh) that hold the project back, each with the command that clears it. Read only; asks nothing online
// (the row already says whether there is anything new), so it is cheap to load each time the sheet opens.

import SwiftUI

struct WhyReport: Decodable, Equatable {
    struct Check: Decodable, Equatable, Identifiable {
        let check: String
        let holds: Bool
        let says: String
        let clear: String?
        var id: String { check + says }
    }
    let project: String
    let held: Int
    let checks: [Check]

    /// Only the checks that hold the project back, in the script's order. Pure.
    var holding: [Check] { checks.filter(\.holds) }

    static func parse(_ data: Data) -> WhyReport? { try? JSONDecoder().decode(WhyReport.self, from: data) }

    /// The section's title. Pure.
    static func title(_ n: Int) -> String {
        n == 1 ? L("Why it is not live: 1 reason", "Warum es nicht live ist: 1 Grund")
               : L("Why it is not live: \(n) reasons", "Warum es nicht live ist: \(n) Gründe")
    }
}

struct WhyNotLiveSection: View {
    let item: Item
    @State private var report: WhyReport?
    @State private var loading: Task<Void, Never>?
    /// Which load is the newest: an older answer that slips past the cancel is dropped.
    @State private var generation = 0

    var body: some View {
        Group {
            if let r = report, !r.holding.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(WhyReport.title(r.holding.count)).font(.callout.weight(.medium))
                    ForEach(r.holding) { c in
                        VStack(alignment: .leading, spacing: 2) {
                            Label(Demo.scrub(c.says, items: [item]), systemImage: "hand.raised.fill")
                                .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                            if let f = c.clear {
                                HStack(spacing: 6) {
                                    Text(Demo.scrub(f, items: [item])).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                                    CopyButton(title: L("Copy", "Kopieren")) { f }
                                        .help(L("Copy the command that clears this", "Den Befehl kopieren, der das aufhebt"))
                                }
                                .padding(.leading, 22)
                            }
                        }
                        .accessibilityElement(children: .contain)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            } else {
                EmptyView()
            }
        }
        .task(id: item.id) { load() }
        .onDisappear { loading?.cancel() }
    }

    private func load() {
        let it = item
        loading?.cancel()
        generation += 1
        let g = generation
        loading = Task {
            let data = try? await Tool.run(["why", "\(it.platform.cli):\(it.name)", "--offline", "--json"], timeout: 30)
            guard !Task.isCancelled else { return }
            if g == generation { report = data.flatMap(WhyReport.parse) }
        }
    }
}
