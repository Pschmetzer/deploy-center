// Deploy Center — What the confirm sheet says before "Deploy": the closed deploy window, what the builds cost, and
// variables the waiting code reads that production does not have.

import SwiftUI

extension Store {
    /// `costNote` for these projects (Vercel builds at their usual price, against the monthly budget).
    func costNote(for items: [Item]) -> String {
        Self.costNote(perBuild: items.map { $0.platform == .vercel ? costs?.perBuild($0.name) : nil },
                      month: monthPace, budget: UserDefaults.standard.double(forKey: "monthlyBudget"))
    }
}

/// Said before the click, not only after it: the deploy window is closed now, so a reason will be asked for.
/// Silent when it is open or the script could not say (the deploy itself asks again).
struct DeployWindowHint: View {
    @State private var closed: String?

    static func text(_ reason: String) -> String {
        L("The deploy window is closed now; a reason is asked for.", "Das Deploy-Fenster ist gerade zu; ein Grund wird abgefragt.")
            + (reason.isEmpty ? "" : " (\(reason))")
    }

    var body: some View {
        Group {
            if let why = closed {
                Label(Self.text(why), systemImage: "clock.badge.exclamationmark").font(.callout).foregroundStyle(Color.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task {
            guard let w = try? await Tool.json(["window", "--json"], as: WindowReply.self, timeout: 30), w.denied else { return }
            closed = w.reason ?? ""
        }
    }
}

/// What `deploys env-check <platform:project> --json` prints; only what the hint needs.
struct EnvCheckReply: Decodable, Equatable {
    struct Missing: Decodable, Equatable { let name: String }
    let missing: [Missing]?

    /// The missing names. The command ends with 1 when a name is missing and still prints its answer. Pure.
    static func names(_ data: Data?) -> [String] {
        guard let data, let r = try? JSONDecoder().decode(EnvCheckReply.self, from: data) else { return [] }
        return (r.missing ?? []).map(\.name)
    }
}

/// "STRIPE_KEY is missing in production", one line per project. A hint only: nothing is held back and nothing asked.
/// Loaded in the background as the question opens; silent when the check could not run.
struct EnvMissingHint: View {
    let items: [Item]
    @State private var missing: [String: [String]] = [:]

    /// The line for one project; nil when nothing is missing. At most three names are written out. Pure.
    static func text(_ names: [String]) -> String? {
        guard let first = names.first else { return nil }
        if names.count == 1 { return L("\(first) is missing in production", "\(first) fehlt in Produktion") }
        let shown = names.prefix(3).joined(separator: ", ")
        let more = names.count > 3 ? L(" and \(names.count - 3) more", " und \(names.count - 3) weitere") : ""
        return L("\(shown)\(more) are missing in production", "\(shown)\(more) fehlen in Produktion")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(items, id: \.id) { i in
                if let line = Self.text(missing[Store.key(i)] ?? []) {
                    Label(items.count > 1 ? "\(Demo.mask(i.name)): \(line)" : line, systemImage: "key.slash")
                        .font(.callout).foregroundStyle(Color.warningText).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task(id: items.map(Store.key)) { await load() }
    }

    private func load() async {
        guard !Demo.on else { return }
        for i in items where missing[Store.key(i)] == nil {
            if Task.isCancelled { return }
            var data: Data?
            do { data = try await Tool.run(["env-check", "\(i.platform.cli):\(i.name)", "--json"], timeout: 60, background: true) }
            catch { data = (error as? ToolError)?.output }
            missing[Store.key(i)] = EnvCheckReply.names(data)
        }
    }
}
