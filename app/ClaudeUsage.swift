// Deploy Center — today's Claude Code tokens (`deploys claude-usage --today --json`, lib/x-claude-usage.sh): the number
// next to the menu bar icon (Settings → "Menu bar shows" → "Claude tokens today") and a line in the menu. Read only.

import SwiftUI

/// The part of `deploys claude-usage --today --json` the menu bar needs.
struct ClaudeUsageDay: Decodable, Equatable {
    struct Total: Decodable, Equatable { let tokens: Double; let usd: Double? }
    let total: Total

    /// "1.2M", "45k", "800": short enough for the menu bar. Pure.
    static func short(_ n: Double) -> String {
        let p = Locale(identifier: "en_US_POSIX")
        if n >= 1e9 { return String(format: "%.1fG", locale: p, n / 1e9) }
        if n >= 1e6 { return String(format: "%.1fM", locale: p, n / 1e6) }
        if n >= 1e3 { return "\(Int((n / 1e3).rounded()))k" }
        return "\(Int(max(0, n)))"
    }

    /// The menu line, e.g. "Claude today: 1.2M tokens · about $3.40". Pure.
    var line: String {
        let t = ClaudeUsageDay.short(total.tokens)
        guard let usd = total.usd else { return L("Claude today: \(t) tokens", "Claude heute: \(t) Tokens") }
        let d = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), usd)
        return L("Claude today: \(t) tokens · about $\(d)", "Claude heute: \(t) Tokens · etwa $\(d)")
    }
}

/// Reads today's sum every two minutes, and only while the menu bar is set to show it (each look reads the transcripts).
@MainActor final class ClaudeUsageWatch: ObservableObject {
    static let shared = ClaudeUsageWatch()
    @Published private(set) var today: ClaudeUsageDay?
    private var timer: Timer?
    private var inFlight = false

    static var wanted: Bool { UserDefaults.standard.string(forKey: MenuBarSummary.Counter.key) == MenuBarSummary.Counter.claude.rawValue }

    func start() {
        guard timer == nil else { return }
        Task { await refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { _ in
            Task { @MainActor in
                guard !PollPace.screensAsleep else { return }
                await ClaudeUsageWatch.shared.refresh()
            }
        }
        timer?.tolerance = 10
    }

    func refresh() async {
        guard ClaudeUsageWatch.wanted, !inFlight else { return }
        inFlight = true; defer { inFlight = false }
        if let d = try? await Tool.json(["claude-usage", "--today", "--top", "1", "--json"], as: ClaudeUsageDay.self, timeout: 60) { today = d }
    }
}
