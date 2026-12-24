// Deploy Center — What the once-a-day "waits for more than N days" reminder says, and where a click on it leads.

import Foundation

extension Store {
    /// The `project` of the reminder's notification: a click shows exactly this list.
    nonisolated static let staleClick = "search:is:stale"
    /// "Build failed: a (9 d) · only not deployed: b (8 d), c (8 d)"
    static func staleBody(_ old: [Item], now: Date = Date()) -> String {
        let one = { (i: Item) in i.name + (i.oldestPendingAt.map { " (\(Int(now.timeIntervalSince($0) / 86400)) \(L("d", "T")))" } ?? "") }
        let names = { (l: [Item]) in l.prefix(5).map(one).joined(separator: ", ") + (l.count > 5 ? " …" : "") }
        let red = old.filter(\.anyFailure), rest = old.filter { !$0.anyFailure }
        var parts: [String] = []
        if !red.isEmpty { parts.append(L("Build failed: ", "Build fehlgeschlagen: ") + names(red)) }
        if !rest.isEmpty { parts.append(L("Only not deployed: ", "Nur nicht ausgeliefert: ") + names(rest)) }
        return parts.joined(separator: " · ")
    }
}
