// Deploy Center — The menu bar's counter ("5 waiting, 2 failed") and its mini list.

import Foundation

enum MenuBarSummary {
    /// "2 building, 5 waiting, 2 failed", "3 waiting", "1 failed"; nil when there is nothing to say.
    static func text(waiting: Int, failed: Int, building: Int = 0) -> String? {
        var parts: [String] = []
        if building > 0 { parts.append(building == 1 ? L("1 building", "1 baut") : L("\(building) building", "\(building) bauen")) }
        if waiting > 0 { parts.append(waitingProjectsText(waiting)) }
        if failed > 0 { parts.append(L("\(failed) failed", "\(failed) fehlgeschlagen")) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Waiting projects muted in the menu bar are still not live: said instead of "everything is live"; nil for none.
    static func muted(_ n: Int) -> String? {
        n > 0 ? L("\(plural(n, "muted project waits", "muted projects wait"))", "\(plural(n, "stummes Projekt wartet", "stumme Projekte warten"))") : nil
    }

    /// The row's rule (Row.keyFigure), a first deploy that failed included. A cancel here is not a failure.
    static func isFailed(_ i: Item) -> Bool { Row.keyFigure(i) == .failed }

    /// Rows whose newest deploy failed, not hidden, a running one not counted, newest first.
    static func failed(_ items: [Item], hidden: (Item) -> Bool) -> [Item] {
        items.filter { isFailed($0) && !$0.state.isActive && !hidden($0) }
            .sorted { ($0.lastAt ?? .distantPast) > ($1.lastAt ?? .distantPast) }
    }

    /// Rows with a build under way (a deploy still queued here has not started), not hidden.
    static func building(_ items: [Item], hidden: (Item) -> Bool) -> Int {
        items.filter { $0.isRunning && $0.state != .queued && !hidden($0) }.count
    }

    /// ⌘1 – ⌘9 for the first nine waiting projects of the menu (they show the project in the window); nil after.
    static func digit(_ index: Int) -> Character? {
        (0..<9).contains(index) ? Character(String(index + 1)) : nil
    }

    /// What the number next to the menu bar icon counts (the menu's "Menu bar shows").
    enum Counter: String, CaseIterable {
        case waiting, failed, critical, total, backlog, disk, claude, codex
        static let key = "menuCounter"
        var title: String {
            switch self {
            case .waiting: return L("Waiting projects", "Wartende Projekte")
            case .failed: return L("Failed deploys", "Fehlgeschlagene Deploys")
            case .critical: return L("Failed critical projects", "Fehlgeschlagene kritische Projekte")
            case .total: return L("Everything that needs a look (waiting + failed)", "Alles, was Aufmerksamkeit braucht (wartend + fehlgeschlagen)")
            case .backlog: return L("Speed backlog", "Speed-Rückstau")
            case .disk: return L("Free disk space", "Freier Speicher")
            case .claude: return L("Claude tokens today", "Claude-Tokens heute")
            case .codex: return L("High Codex findings", "Hohe Codex-Funde")
            }
        }
    }

    /// "12 GB", "0.4 GB" (under 10 GB one decimal, so less than a gigabyte is not shown as "0 GB").
    static func freeText(_ bytes: Int64) -> String {
        let gb = Double(max(0, bytes)) / 1e9
        if gb >= 10 { return "\(Int(gb)) GB" }
        return String(format: "%.1f GB", locale: Locale(identifier: "en_US_POSIX"), gb)
    }

    /// nil: nothing next to the icon.
    static func counter(_ c: Counter, waiting: Int, failed: Int, backlog: Int?, freeBytes: Int64?, critical: Int = 0, claudeTokens: Double? = nil, codexHigh: Int? = nil) -> String? {
        switch c {
        case .codex: return codexHigh.flatMap { $0 > 0 ? "\($0)" : nil }
        case .waiting: return waiting > 0 ? "\(waiting)" : nil
        case .failed: return failed > 0 ? "\(failed)" : nil
        case .critical: return critical > 0 ? "\(critical)" : nil
        case .total: return waiting + failed > 0 ? "\(waiting + failed)" : nil
        case .backlog: return backlog.flatMap { $0 > 0 ? "\($0)" : nil }
        case .disk: return freeBytes.map(freeText)
        case .claude: return claudeTokens.flatMap { $0 > 0 ? ClaudeUsageDay.short($0) : nil }
        }
    }

    /// The project that went live last (its newest deploy did not fail and none is running), not hidden.
    static func lastLive(_ items: [Item], hidden: (Item) -> Bool) -> Item? {
        items.filter { $0.lastAt != nil && !isFailed($0) && !$0.state.isActive && !hidden($0) }
            .max { ($0.lastAt ?? .distantPast) < ($1.lastAt ?? .distantPast) }
    }

    static func lastLiveLine(_ name: String, at: Date, now: Date = Date()) -> String {
        let m = max(0, Int(now.timeIntervalSince(at) / 60))
        let ago = m < 60 ? L("\(m) min ago", "vor \(m) min") : m < 2880 ? L("\(m / 60) h ago", "vor \(m / 60) h") : L("\(m / 1440) days ago", "vor \(m / 1440) Tagen")
        return L("Last live: \(name) \(ago)", "Zuletzt live: \(name) \(ago)")
    }
}
