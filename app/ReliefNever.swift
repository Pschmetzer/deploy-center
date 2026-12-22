// Deploy Center — What belongs to the "never suggest" list: since when an app is on it, why, and whether it is time to
// look at it again. The list itself stays in perf.json ("quitApps.neverSuggest"); this is perf/relief-never.json,
// readable by this user only. An app never leaves the list on its own.

import Foundation

struct ReliefNever: Equatable {
    struct Entry: Codable, Equatable {
        /// When it was put on the list, or first seen there.
        var since: Double
        var reason: String = ""
        /// "Keep" was clicked then: 30 more days.
        var kept: Double? = nil
    }
    static let days = 30
    var entries: [String: Entry] = [:]

    static func read(_ file: URL) -> ReliefNever {
        guard let d = try? Data(contentsOf: file), let e = try? JSONDecoder().decode([String: Lossy<Entry>].self, from: d) else { return ReliefNever() }
        return ReliefNever(entries: e.compactMapValues(\.value))
    }
    func write(_ file: URL) {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        if let d = try? enc.encode(entries) { try? PrivateFile.write(d, to: file) }
    }

    /// Follows the list in perf.json: a new one starts now, one taken off is forgotten with its reason.
    mutating func sync(_ listed: [String], now: Date = Date()) {
        entries = Dictionary(listed.map { ($0, entries[$0] ?? Entry(since: now.timeIntervalSince1970)) }, uniquingKeysWith: { a, _ in a })
    }

    /// On the list for 30 days, or that long since the last "Keep".
    func due(_ id: String, now: Date = Date()) -> Bool {
        guard let e = entries[id] else { return false }
        return now.timeIntervalSince1970 - (e.kept ?? e.since) >= Double(Self.days) * 86_400
    }
    mutating func keep(_ id: String, now: Date = Date()) { entries[id]?.kept = now.timeIntervalSince1970 }
    mutating func reason(_ id: String, _ text: String) { entries[id]?.reason = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)) }
}
