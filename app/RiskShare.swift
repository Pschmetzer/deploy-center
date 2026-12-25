// Deploy Center — The risk of what waits and the autofix at work, for the iPhone: it cannot work them out itself.

import Foundation

@MainActor
enum RiskShare {
    /// Red and yellow ratings of waiting projects, the red ones first, at most 30 (the keychain item stays small).
    static func risks(_ items: [Item]) -> [String: String]? {
        let rated = items.compactMap { i -> (String, Bool, String)? in
            guard i.hasNewCommits, let r = i.risk, r.level == "red" || r.level == "yellow" else { return nil }
            let why = (r.reasons.first { $0.level == "red" } ?? r.reasons.first).map { r.text($0) } ?? ""
            return ("\(i.platform.rawValue)/\(i.id)", r.isRed, r.level + "|" + String(why.prefix(120)))
        }.sorted { ($0.1 ? 0 : 1, $0.0) < ($1.1 ? 0 : 1, $1.0) }.prefix(30)
        return rated.isEmpty ? nil : Dictionary(rated.map { ($0.0, $0.2) }, uniquingKeysWith: { a, _ in a })
    }

    /// The keys of the failed projects an autofix is on, at most 30.
    static func autofixing(_ items: [Item]) -> [String]? {
        let keys = items.map { "\($0.platform.rawValue)/\($0.id)" }.sorted().prefix(30)
        return keys.isEmpty ? nil : Array(keys)
    }
}
