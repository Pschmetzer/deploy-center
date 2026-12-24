// Deploy Center — The summary of a batch run ("Sammellauf") as Markdown, for a ticket or a chat:
// live / failed / skipped with duration and commit title. Pure text from rows; it reads nothing and sends nothing.

import Foundation

enum RunMarkdown {
    struct Row: Equatable {
        enum Outcome { case live, failed, skipped }
        let name: String
        let outcome: Outcome
        let seconds: Double?
        /// The commit title that went out (or failed); empty when unknown.
        let commit: String
    }

    /// Markdown escapes for a table cell or list line: no line break, no pipe.
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "|", with: "\\|").trimmingCharacters(in: .whitespaces)
    }

    private static func block(_ title: String, _ rows: [Row]) -> [String] {
        guard !rows.isEmpty else { return [] }
        var out = ["", "## \(title) (\(rows.count))"]
        for r in rows {
            var line = "- **\(clean(r.name))**"
            if let s = r.seconds, s.isFinite, s >= 0 { line += " · " + Journal.duration(s) }
            if !clean(r.commit).isEmpty { line += " – " + clean(r.commit) }
            out.append(line)
        }
        return out
    }

    /// The whole text; the three groups keep the order of `rows`, an empty group is left out.
    static func make(_ rows: [Row]) -> String {
        let live = rows.filter { $0.outcome == .live }, failed = rows.filter { $0.outcome == .failed }, skipped = rows.filter { $0.outcome == .skipped }
        let head = L("# Deploy run: \(live.count) live, \(failed.count) failed, \(skipped.count) skipped",
                     "# Deploy-Lauf: \(live.count) live, \(failed.count) fehlgeschlagen, \(skipped.count) übersprungen")
        let lines = [head] + block(L("Live", "Live"), live) + block(L("Failed", "Fehlgeschlagen"), failed) + block(L("Skipped", "Übersprungen"), skipped)
        return lines.joined(separator: "\n") + "\n"
    }

    /// A row from a journal entry; a result that is no deploy outcome (preview, rollback of older apps) gives nil.
    static func row(_ e: JournalEntry, commit: String = "") -> Row? {
        switch e.result {
        case "live", "forced": return Row(name: e.name, outcome: .live, seconds: e.seconds, commit: commit)
        case "failed": return Row(name: e.name, outcome: .failed, seconds: e.seconds, commit: commit)
        case "skipped": return Row(name: e.name, outcome: .skipped, seconds: nil, commit: commit)
        default: return nil
        }
    }
}
