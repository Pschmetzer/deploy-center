// Deploy Center for iPhone — the audit log over several files (ideas 74 items 258–260, 270, 314): one file per month
// (UTC), a new part when a file would pass 5 MB, the chain going on across files (the first line of a file carries the
// hash of the last line of the file before), files past the retention period removed whole, and whether the person may
// clear the log (not when the managed configuration locks it). Pure: names, texts and dates in, decisions out;
// AuditTrail does the reading and writing. Foundation only, tested by ios/Tests/audit-rotation-tests.swift.

import Foundation

enum AuditRotation {
    /// The file written before there were monthly files; it comes first and never expires by its month.
    static let legacyName = "audit.jsonl"
    static let maxBytes = 5_000_000
    /// The periods the person can choose (days); the managed configuration may only make it longer. Without either
    /// the log keeps everything (Retention.days(.audit): the evidence outlives the phone's own cleaning).
    static let choices = [90, 365]
    /// The UserDefaults key of the person's choice.
    static let daysKey = "auditRetentionDays"

    struct Part: Comparable, Equatable {
        var month: String   // "YYYY-MM", "" for the legacy file
        var part: Int
        static func < (a: Part, b: Part) -> Bool { a.month != b.month ? a.month < b.month : a.part < b.part }
    }

    static func month(_ d: Date) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let x = c.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", x.year ?? 1970, x.month ?? 1)
    }

    /// "audit-2026-12.jsonl", a second part "audit-2026-12.2.jsonl".
    static func name(_ p: Part) -> String {
        p.month.isEmpty ? legacyName : "audit-\(p.month)" + (p.part > 1 ? ".\(p.part)" : "") + ".jsonl"
    }

    /// The part a file name stands for; nil for any other file.
    static func part(of name: String) -> Part? {
        if name == legacyName { return Part(month: "", part: 1) }
        guard name.hasPrefix("audit-"), name.hasSuffix(".jsonl") else { return nil }
        let core = name.dropFirst(6).dropLast(6).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard let m = core.first, m.range(of: #"^[0-9]{4}-(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil else { return nil }
        if core.count == 1 { return Part(month: m, part: 1) }
        guard core.count == 2, let n = Int(core[1]), n >= 2, String(n) == core[1] else { return nil }
        return Part(month: m, part: n)
    }

    /// The log's files in their order (the legacy file first, then by month and part). Other names are left out.
    static func ordered(_ names: [String]) -> [String] {
        names.compactMap { n in part(of: n).map { (n, $0) } }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// Item 258: the file the next line goes to. <sizes>: the log's files and their sizes in bytes. The newest file
    /// when it is of this month (or of a later one: a clock set back does not reorder the log) and the line still fits,
    /// else a new part or the new month's first file.
    static func target(sizes: [String: Int], at: Date, adding: Int, maxBytes: Int = maxBytes) -> String {
        let now = Part(month: month(at), part: 1)
        guard let last = ordered(Array(sizes.keys)).last, let lp = part(of: last) else { return name(now) }
        if lp.month.isEmpty || lp.month < now.month { return name(now) }
        if (sizes[last] ?? 0) + adding > maxBytes, (sizes[last] ?? 0) > 0 { return name(Part(month: lp.month, part: lp.part + 1)) }
        return last
    }

    /// Item 260: the line before the next one: the last line of the newest file that has one.
    static func prevLine(_ texts: [(name: String, text: String)]) -> String? {
        let byName = Dictionary(texts.map { ($0.name, $0.text) }, uniquingKeysWith: { a, _ in a })
        for n in ordered(Array(byName.keys)).reversed() { if let l = AuditLog.lastLine(byName[n] ?? "") { return l } }
        return nil
    }

    /// All files as one text in their order, each ending in a newline, so AuditLog.verify checks the chain across them.
    static func joined(_ texts: [(name: String, text: String)]) -> String {
        let byName = Dictionary(texts.map { ($0.name, $0.text) }, uniquingKeysWith: { a, _ in a })
        return ordered(Array(byName.keys)).map { n -> String in
            let t = byName[n] ?? ""
            return t.isEmpty || t.hasSuffix("\n") ? t : t + "\n"
        }.joined()
    }

    /// Item 259: the days entries are kept: the person's choice (one of `choices`), never shorter than the managed
    /// configuration's. nil: neither is set, nothing expires.
    static func keepDays(user: Int?, managed: ManagedConfig) -> Int? {
        let mine = user.flatMap { choices.contains($0) ? $0 : nil }
        guard mine != nil || (managed.auditRetentionDays ?? 0) > 0 else { return nil }
        return managed.auditDays(user: mine ?? 0)
    }

    /// The files whose whole month ended more than <keepDays> ago. Never the newest file (the chain goes on from it) and
    /// never the legacy file (it has no month; it stays capped by lines as before).
    static func expired(_ names: [String], keepDays: Int?, now: Date) -> [String] {
        let list = ordered(names)
        guard let keepDays, keepDays > 0, list.count > 1 else { return [] }
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let cutoff = now.addingTimeInterval(-Double(keepDays) * 86400)
        return list.dropLast().filter { n in
            guard let p = part(of: n), !p.month.isEmpty else { return false }
            let ym = p.month.split(separator: "-").compactMap { Int($0) }
            guard ym.count == 2, let start = c.date(from: DateComponents(year: ym[0], month: ym[1], day: 1)),
                  let end = c.date(byAdding: .month, value: 1, to: start) else { return false }
            return end <= cutoff
        }
    }

    /// Item 270: whether the person may clear the log; the managed configuration's auditLogLocked says no.
    static func mayClear(_ managed: ManagedConfig) -> Bool { managed.auditLogLocked != true }
}
