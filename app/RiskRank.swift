// Deploy Center — How risky what waits is (IDEEN-NACHTRAG 32, 34): `is:risky` in the search and the sort
// "Risk first". A pure rule over what the risk check already says; nothing is started or changed.

import Foundation

@MainActor
enum RiskRank {
    /// From this many waiting commits a queue counts as big.
    static let bigQueue = 10

    /// Waits, and brings a migration, a red risk or a big queue.
    static func isRisky(_ i: Item) -> Bool {
        guard i.hasNewCommits else { return false }
        return SearchFilter.hasMigration(i) || i.risk?.isRed == true || (i.pendingCommits ?? 0) >= bigQueue
    }

    /// The row's risk chip: a red risk, or a migration in a big queue (also when yellow). nil: no chip.
    static func chip(_ i: Item) -> String? {
        guard i.hasNewCommits, let r = i.risk else { return nil }
        let big = (i.pendingCommits ?? 0) >= bigQueue
        guard r.isRed || (big && SearchFilter.hasMigration(i)) else { return nil }
        let word = r.isRed ? Row.riskWord(r) : L("migration", "Migration")
        return big ? word + L(", big queue", ", große Warteschlange") : word
    }

    /// Higher = look at it first: migration 100, red 50 (yellow 20), one point per waiting commit,
    /// one per day of waiting. Rows with nothing waiting score 0.
    static func score(_ i: Item, now: Date = Date()) -> Int {
        guard i.hasNewCommits else { return 0 }
        var s = i.pendingCommits ?? 0
        if SearchFilter.hasMigration(i) { s += 100 }
        switch i.risk?.level { case "red": s += 50; case "yellow": s += 20; default: break }
        if let since = i.oldestPendingAt { s += max(0, Int(now.timeIntervalSince(since) / 86_400)) }
        return s
    }
}
