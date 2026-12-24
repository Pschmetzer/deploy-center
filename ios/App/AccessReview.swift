// Deploy Center for iPhone — the access review of the keys on this phone (SOC 2 CC6.2/CC6.3, ISO 27001 A.5.18): the list
// of keys (host, age, never a value), when it was last confirmed, and whether a review is due. The same rule as
// `deploys keys review` on the Mac (lib/x-keys.sh): due when never confirmed or `every` days after the last confirmation;
// a key older than `maxAge` days should be rotated. Foundation only, so ios/Tests checks it on any machine.

import Foundation

enum AccessReview {
    struct Key: Equatable {
        var host: String        // Vercel, Render, GitHub
        var ageDays: Int?       // since it was saved on this phone; nil when not known
        var borrowed = false    // came with the Mac link, not saved here
    }

    struct Status: Equatable {
        var due: Bool
        var daysSince: Int?     // since the last confirmation
        var dueIn: Int          // days until the next review (0 when due)
        var old: [String]       // hosts whose key is older than maxAge
    }

    static func days(from a: Date, to b: Date) -> Int { Int(floor(b.timeIntervalSince(a) / 86400)) }

    static func status(keys: [Key], lastConfirmed: Date?, now: Date, every: Int = 90, maxAge: Int = 90) -> Status {
        let old = keys.filter { ($0.ageDays ?? 0) >= maxAge }.map(\.host)
        guard let last = lastConfirmed, last <= now else { return Status(due: true, daysSince: nil, dueIn: 0, old: old) }
        let since = days(from: last, to: now)
        return Status(due: since >= every, daysSince: since, dueIn: max(every - since, 0), old: old)
    }

    /// A text to send to the IT: host, age, where it came from. Never a value, never a part of one.
    static func inventory(_ keys: [Key], device: String, at now: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        var lines = [L("Keys on \(device), \(f.string(from: now)):", "Schlüssel auf \(device), \(f.string(from: now)):")]
        if keys.isEmpty { lines.append(L("  none", "  keine")) }
        for k in keys.sorted(by: { $0.host < $1.host }) {
            let age = k.ageDays.map { $0 == 1 ? L("1 day old", "1 Tag alt") : L("\($0) days old", "\($0) Tage alt") } ?? L("age not known", "Alter unbekannt")
            let from = k.borrowed ? L("from the Mac link", "aus der Mac-Kopplung") : L("saved on this device", "auf diesem Gerät gespeichert")
            lines.append("  \(k.host): \(age), \(from)")
        }
        return lines.joined(separator: "\n")
    }

    static func summary(_ s: Status) -> String {
        if s.daysSince == nil { return L("Never confirmed: look at the list and confirm it.", "Nie bestätigt: Liste ansehen und bestätigen.") }
        if s.due, s.daysSince == 1 { return L("A review is due: confirmed yesterday.", "Eine Prüfung ist fällig: gestern bestätigt.") }
        if s.due { return L("A review is due: confirmed \(s.daysSince ?? 0) days ago.", "Eine Prüfung ist fällig: vor \(s.daysSince ?? 0) Tagen bestätigt.") }
        if s.dueIn == 1 { return L("Next review tomorrow.", "Nächste Prüfung morgen.") }
        return L("Next review in \(s.dueIn) days.", "Nächste Prüfung in \(s.dueIn) Tagen.")
    }
}
