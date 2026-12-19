// Deploy Center for iPhone — fewer names where a name is not needed (IDEEN-74 J744–J748): initials for authors on the
// screen, and stable stand-ins ("Person 1") in an export that leaves the company. Pure: ios/Tests checks it.

import Foundation

enum Pseudonym {
    /// Up to two initials of a name or login, upper case: "Ada Lovelace" → "AL", "dev-one" → "DO", "Ölaf" → "Ö",
    /// "李小龍" → "李". Letters only (grapheme clusters, so an accent or an emoji stays whole); "?" when there is none.
    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" || $0 == "." }).filter { $0.contains(where: \.isLetter) }
        let letters = words.prefix(2).compactMap { $0.first(where: \.isLetter).map { String($0).uppercased() } }
        return letters.isEmpty ? "?" : letters.joined()
    }

    /// Stand-ins for one export: the same person is always the same "Person n" within it, numbered in the order they
    /// first appear; another export (another salt) numbers anew, so two exports cannot be joined by the numbers alone.
    struct Map {
        private(set) var salt: String
        private var seen: [String: Int] = [:]
        init(salt: String = UUID().uuidString) { self.salt = salt }
        /// The stand-in for <name>; an empty name stays empty.
        mutating func name(_ n: String) -> String {
            let k = n.trimmingCharacters(in: .whitespaces).lowercased()
            guard !k.isEmpty else { return "" }
            if let i = seen[k] { return "Person \(i)" }
            let i = seen.count + 1
            seen[k] = i
            return "Person \(i)"
        }
        /// A short tag that is the same for one person in this export only (a salted hash), for a column that must join.
        func tag(_ n: String) -> String {
            String(SHA256.hex(salt + "\u{1F}" + n.trimmingCharacters(in: .whitespaces).lowercased()).prefix(8))
        }
        var count: Int { seen.count }
    }

    /// The rows of an export with the people in <columns> replaced by stand-ins of one map.
    static func rows(_ rows: [[String: String]], columns: [String], map: inout Map) -> [[String: String]] {
        rows.map { r in
            var o = r
            for c in columns { if let v = r[c] { o[c] = map.name(v) } }
            return o
        }
    }
}
