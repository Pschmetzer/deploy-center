// Deploy Center for iPhone — an ended client (IDEEN-74 R 1143, 1144): its accounts are not read any more, and deleting
// its data removes the keys, history and labels and gives a report. Apart from Tenants.swift because it needs the
// accounts (Accounts.swift, with the keychain), which ios/Tests/team-rules.sh cannot build on Linux. Pure logic.

import Foundation

extension Tenants {
    // MARK: An ended client (1143, 1144)

    /// An account of an ended client is not read any more; its audit lines stay. Paused accounts are read again later.
    static func reads(_ a: Account) -> Bool { !a.paused && a.ended == nil }

    struct Removal: Equatable {
        var keys: [String]
        var defaults: [String]
        var history: [String]
        /// Project keys whose client label goes.
        var labels: [String]
    }

    /// What deleting an ended client's data removes: the keys, stamps, cache and history of its accounts (Accounts.removal)
    /// and the client labels of its projects. The audit log stays: it is what a contract asks to keep.
    static func removal(client: String, accounts: [Account], labels: [String: String], projectKeys: Set<String>, historyKeys: [String]) -> Removal {
        var r = Removal(keys: [], defaults: [], history: [], labels: [])
        for a in accounts where matches(a.label, client) {
            let x = Accounts.removal(a, projectKeys: projectKeys, historyKeys: historyKeys)
            r.keys += x.keys; r.defaults += x.defaults; r.history += x.history
        }
        r.labels = labels.filter { matches($0.value, client) }.map(\.key).sorted()
        r.history += historyKeys.filter { r.labels.contains($0) && !r.history.contains($0) }
        return r
    }

    /// The report of a deletion, to keep or send to the client: what went, never a key.
    static func removalReport(client: String, _ r: Removal, now: Date) -> String {
        let f = ISO8601DateFormatter()
        return [L("Data of the client \(client) deleted from this iPhone on \(f.string(from: now)).", "Daten des Kunden \(client) am \(f.string(from: now)) von diesem iPhone gelöscht."),
                L("Keys: \(r.keys.count) · settings: \(r.defaults.count) · history entries: \(r.history.count) · project labels: \(r.labels.count)",
                  "Schlüssel: \(r.keys.count) · Einstellungen: \(r.defaults.count) · Verlaufseinträge: \(r.history.count) · Projekt-Etiketten: \(r.labels.count)"),
                L("The audit log stays. Keys at the providers stay valid: revoke them there.",
                  "Das Audit-Protokoll bleibt. Schlüssel bei den Anbietern bleiben gültig: dort widerrufen.")].joined(separator: "\n")
    }
}
