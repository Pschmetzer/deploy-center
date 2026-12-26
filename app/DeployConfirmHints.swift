// Deploy Center — What the confirm sheet says before "Deploy": the closed deploy window, and what the builds cost.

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
        .alwaysThere()
        .task {
            guard let w = try? await Tool.json(["window", "--json"], as: WindowReply.self, timeout: 30), w.denied else { return }
            closed = w.reason ?? ""
        }
    }
}
