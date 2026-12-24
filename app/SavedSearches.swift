// Deploy Center — Saved searches and the parsed search query of the main window (moved out of MainWindow.swift).

import SwiftUI
import AppKit

/// The list of saved searches: one per line in a user default, at most 12, newest first, no duplicates.
enum SavedSearches {
    static let limit = 12
    static func parse(_ raw: String) -> [String] { raw.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    static func adding(_ q: String, to raw: String) -> String {
        let t = q.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard !t.isEmpty else { return raw }
        return ([t] + parse(raw).filter { $0 != t }).prefix(limit).joined(separator: "\n")
    }
    static func removing(_ q: String, from raw: String) -> String { parse(raw).filter { $0 != q }.joined(separator: "\n") }
}

/// The row counts behind the saved searches, kept until the list they were counted on changes.
final class SavedCounts {
    private var key = "", values: [String: Int] = [:]
    func counts(_ queries: [String], key new: String, _ count: (String) -> Int) -> [String: Int] {
        if new != key { key = new; values = [:] }
        for q in queries where values[q] == nil { values[q] = count(q) }
        return values
    }
}

/// The search box text split into operators (`is:failed`, `is:waiting`, `platform:render` or `host:render`, `repo:name`) and the words to find.
struct SearchQuery {
    /// The search text with `is:failed` added, or removed when it is there.
    static func toggledFailed(_ raw: String) -> String {
        let words = raw.split(separator: " ").map(String.init)
        if words.contains(where: { $0.lowercased() == "is:failed" }) { return words.filter { $0.lowercased() != "is:failed" }.joined(separator: " ") }
        return (words + ["is:failed"]).joined(separator: " ")
    }
    var failed = false
    var waiting = false
    var running = false
    /// `is:live`: the newest deploy went live and nothing is running now. `domain:shop`: part of the live address.
    var live = false
    var domain: String?
    var platform: String?
    var repo: String?
    /// `is:pinned`, `is:auto`, `is:migration`, `has:note`, `color:red`, `branch:dev`, `pr:123`.
    var pinned = false, auto = false, migration = false, risky = false, noted = false
    /// `is:stale`: waiting longer than the reminder's days (Settings), 7 without one.
    var stale = false
    /// Read once per query, not once per row.
    var staleDays = 7
    /// `is:unread`: commits that came since the app was last left.
    var unread = false
    /// Operators written with "-" or "!" in front: what matches them is left out.
    var excluded: [SearchQuery] = []
    var color: String?, branch: String?, pr: Int?
    /// `group:team-a`: the person's own group (ProjectGroups).
    var group: String?
    /// `file:migrations`: a file the risk check named in what waits.
    var file: String?
    var text = ""
    /// Each word on its own (a quoted phrase is one): all of them have to be found.
    var terms: [String] = []
    /// A word that looks like an operator but is none (`is:faild`): what it was probably meant to be.
    var typo: (word: String, suggestion: String)?

    static let operators = ["is:failed", "is:waiting", "is:running", "is:building", "is:live", "is:pinned", "is:auto", "is:stale", "is:migration", "is:risky", "is:unread", "has:note", "platform:vercel", "platform:render", "host:vercel", "host:render"]

    /// What the word being typed (the last one) could become; empty unless it starts like an operator.
    static func completions(for raw: String) -> [String] {
        guard let last = raw.split(separator: " ", omittingEmptySubsequences: false).last else { return [] }
        var w = last.lowercased()
        if w.hasPrefix("-") || w.hasPrefix("!") { w = String(w.dropFirst()) }
        guard w.contains(":") || w == "is" || w == "has" || w == "host" || w == "platform" || w == "group" else { return [] }
        // The person's own groups are completed too (ProjectGroups).
        return (operators + ProjectGroups.names().map { "group:" + $0.lowercased() }).filter { $0.hasPrefix(w) && $0 != w }
    }

    /// `raw` with the word being typed replaced by `op` (its "-" or "!" stays).
    static func completing(_ raw: String, with op: String) -> String {
        var words = raw.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let last = words.popLast() ?? ""
        let sign = last.hasPrefix("-") || last.hasPrefix("!") ? String(last.prefix(1)) : ""
        words.append(sign + op)
        return words.joined(separator: " ") + " "
    }

    /// Words split at spaces, except inside double quotes: `"my app" is:failed` is a phrase and an operator.
    /// A quoted word is never an operator (`"is:failed"` looks for that text). An open quote runs to the end.
    static func tokens(_ raw: String) -> [(text: String, quoted: Bool)] {
        var out: [(String, Bool)] = []
        var cur = "", inQuote = false, wasQuoted = false
        for ch in raw {
            if ch == "\"" { inQuote.toggle(); wasQuoted = true; continue }
            if ch == " " && !inQuote {
                if !cur.isEmpty { out.append((cur, wasQuoted)) }
                cur = ""; wasQuoted = false; continue
            }
            cur.append(ch)
        }
        if !cur.isEmpty { out.append((cur, wasQuoted)) }
        return out
    }

    /// The closest known operator within two edits, for a word with an operator's shape.
    static func suggestion(for word: String) -> String? {
        let l = word.lowercased()
        guard let colon = l.firstIndex(of: ":"), colon != l.startIndex else { return nil }
        let best = operators.map { ($0, distance(l, $0)) }.min { $0.1 < $1.1 }
        if let best, best.1 <= 2, best.1 > 0 { return best.0 }
        return nil
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        var prev = Array(0...y.count)
        for i in 1...max(x.count, 1) where !x.isEmpty {
            var row = [i]
            for j in 1...max(y.count, 1) where !y.isEmpty {
                row.append(min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)))
            }
            prev = row
        }
        return prev.last ?? 0
    }

    init(_ raw: String) {
        var words: [String] = []
        for (w, quoted) in Self.tokens(raw) {
            let l = w.lowercased()
            if quoted { words.append(w) }
            else if l.count > 1 && (l.hasPrefix("-") || l.hasPrefix("!")) {
                let inner = SearchQuery(String(w.dropFirst()))
                // Only a known operator is excluded; "-api" stays a word to find.
                if inner.terms.isEmpty { excluded.append(inner) } else { words.append(w) }
            }
            else if l == "is:failed" { failed = true }
            else if l == "is:waiting" { waiting = true }
            else if l == "is:running" || l == "is:building" { running = true }
            else if l == "is:live" { live = true }
            else if l.hasPrefix("domain:"), l.count > 7 { domain = String(l.dropFirst(7)) }
            else if l == "is:pinned" { pinned = true }
            else if l == "is:auto" { auto = true }
            else if l == "is:stale" {
                stale = true
                let d = UserDefaults.standard.integer(forKey: "staleDays")
                if d > 0 { staleDays = d }
            }
            // `age:>7d`: like is:stale, with the days typed.
            else if l.hasPrefix("age:>"), let n = Int(l.dropFirst(5).replacingOccurrences(of: "d", with: "")), n > 0 { stale = true; staleDays = n }
            else if l == "is:unread" { unread = true }
            else if l == "is:migration" { migration = true }
            else if l == "is:risky" { risky = true }
            else if l == "has:note" { noted = true }
            else if l.hasPrefix("group:"), l.count > 6 { group = String(l.dropFirst(6)) }
            else if l.hasPrefix("color:"), l.count > 6 { color = String(l.dropFirst(6)) }
            else if l.hasPrefix("branch:"), l.count > 7 { branch = String(l.dropFirst(7)) }
            else if l.hasPrefix("file:"), l.count > 5 { file = String(l.dropFirst(5)) }
            else if l.hasPrefix("pr:"), let n = Int(l.dropFirst(3).drop { $0 == "#" }) { pr = n }
            else if l.hasPrefix("platform:"), Platform.allCases.contains(where: { $0.cli == String(l.dropFirst(9)) }) { platform = String(l.dropFirst(9)) }
            else if l.hasPrefix("host:"), Platform.allCases.contains(where: { $0.cli == String(l.dropFirst(5)) }) { platform = String(l.dropFirst(5)) }
            else if l.hasPrefix("repo:"), l.count > 5 { repo = String(l.dropFirst(5)) }
            else {
                if typo == nil, let sug = Self.suggestion(for: w) { typo = (w, sug) }
                words.append(w)
            }
        }
        terms = words
        text = words.joined(separator: " ")
    }
}

/// The journal the `pr:` search reads: loaded once and kept until the app writes to the journal, or
/// for 30 seconds (the script appends too), instead of all archives again on every redraw of the list.
@MainActor enum SearchJournal {
    private static var cached: (at: Date, entries: [JournalEntry])?
    private static var observer: NSObjectProtocol?
    /// How far back the `pr:` search, the window's figures and "today" look. Every pull request event is a line too,
    /// so a few hundred would not reach back to the morning.
    nonisolated static let limit = 3000
    static func recent() -> [JournalEntry] {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: Journal.didAppend, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { cached = nil }
            }
        }
        if let c = cached, Date().timeIntervalSince(c.at) < 30 { return c.entries }
        let e = Journal.load(limit: limit)
        cached = (Date(), e)
        return e
    }
}
