// Deploy Center — The Claude accounts' weekly use and reset for the "Claude state" widget, the menu bar line and the
// "How is it going?" shortcut. It only reads `deploys prs claude plan --json` (no --probe: no Claude call is made;
// it shows what the last check left) every few minutes. Read-only.

import Combine
import Foundation

@MainActor final class ClaudeStateWatch: ObservableObject {
    static let shared = ClaudeStateWatch()
    @Published private(set) var plan: ClaudePlan?
    private var timer: Timer?
    private var busy = false

    func start() {
        guard timer == nil else { return }
        Task { await refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in Task { @MainActor in await ClaudeStateWatch.shared.refresh() } }
    }

    func refresh() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        if let p = try? await Tool.json(["prs", "claude", "plan", "--json"], as: ClaudePlan.self, timeout: 60, background: true), p != plan { plan = p }
    }

    /// The accounts as the snapshot carries them; the week in whole percent so a few tenths do not rewrite it.
    func accounts(masked: Bool, mask: (String) -> String) -> [DeploySnapshot.Today.ClaudeAccount]? {
        guard let p = plan else { return nil }
        return p.accounts.enumerated().map { n, a in
            let label = a.name == "default" ? L("Default", "Standard") : a.name
            return .init(name: masked ? L("Account \(n + 1)", "Konto \(n + 1)") : mask(label),
                         weekPercent: a.week.map { Int(($0 * 100).rounded()) },
                         resetsAt: a.resetsAt.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil },
                         ready: a.ready, active: a.active)
        }
    }
}
