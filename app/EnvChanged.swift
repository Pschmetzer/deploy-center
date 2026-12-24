// Deploy Center — Variables changed since the live deploy (`deploys env-age`): the site uses them only after a redeploy,
// while the list says "up to date". Read after the Vercel list, at most once an hour and after a new live deploy.
// Names and dates only. Nothing here starts a deploy: the row's button opens the usual question.

import SwiftUI

@MainActor
final class EnvChanged: ObservableObject {
    static let shared = EnvChanged()
    struct Hit: Equatable, Sendable { let names: [String]; let live: Date }

    /// Per Vercel project name.
    @Published private(set) var found: [String: Hit] = [:]
    private var seen: [String: Date] = [:]
    private var checked: Date?
    private var running = false

    /// The changed variables of a row; none once another deploy is live than the one compared.
    func names(_ item: Item) -> [String] {
        guard item.platform == .vercel, let hit = found[item.name], hit.live == item.lastAt else { return [] }
        return hit.names
    }

    func check(_ items: [Item]) {
        let live = Dictionary(items.compactMap { i in i.lastAt.map { (i.name, $0) } }, uniquingKeysWith: { a, _ in a })
        guard !Demo.on, !running, Self.due(live, seen: seen, checked: checked, now: Date()) else { return }
        running = true
        Task {
            let report = EnvAgeReport.parse(try? await Tool.run(["env-age", "--json"], timeout: 180))
            // A failed read keeps what was found and waits like a good one.
            seen = live; checked = Date(); running = false
            if let report { found = Self.hits(report, live: live) }
        }
    }

    nonisolated static func due(_ live: [String: Date], seen: [String: Date], checked: Date?, now: Date) -> Bool {
        guard !live.isEmpty else { return false }
        guard let checked else { return true }
        return now.timeIntervalSince(checked) >= 3600 || live.contains { seen[$0.key] != $0.value }
    }

    nonisolated static func hits(_ report: EnvAgeReport, live: [String: Date]) -> [String: Hit] {
        var out: [String: Hit] = [:]
        for p in report.projects where p.platform == "vercel" {
            if let names = p.changed, !names.isEmpty, let at = live[p.project] { out[p.project] = Hit(names: names, live: at) }
        }
        return out
    }

    nonisolated static func note(_ n: Int) -> String {
        n == 1 ? L("1 variable changed, active only after a redeploy", "1 Variable geändert, erst nach Redeploy aktiv")
               : L("\(n) variables changed, active only after a redeploy", "\(n) Variablen geändert, erst nach Redeploy aktiv")
    }
}

/// The row's note, with "Redeploy …" where a deploy can start.
struct EnvChangedNote: View {
    let item: Item
    var onRedeploy: (() -> Void)?
    @ObservedObject var env = EnvChanged.shared

    var body: some View {
        let names = env.names(item)
        if !names.isEmpty {
            Label(EnvChanged.note(names.count), systemImage: "arrow.triangle.2.circlepath")
                .font(.caption.weight(.semibold)).foregroundStyle(Color.warningText).lineLimit(1)
                .help(names.joined(separator: ", "))
            if let onRedeploy {
                Button(L("Redeploy …", "Neu deployen …"), action: onRedeploy).buttonStyle(.link).font(.caption)
            }
        }
    }
}

/// The same in the deploy question, per project.
struct EnvChangedConfirm: View {
    let items: [Item]
    @ObservedObject var env = EnvChanged.shared

    var body: some View {
        ForEach(items.filter { !env.names($0).isEmpty }, id: \.id) { i in
            Label("\(Demo.mask(i.name)): " + EnvChanged.note(env.names(i).count), systemImage: "arrow.triangle.2.circlepath")
                .font(.callout).foregroundStyle(Color.warningText)
                .help(env.names(i).joined(separator: ", "))
        }
    }
}
