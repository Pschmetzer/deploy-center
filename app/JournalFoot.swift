// Deploy Center — Two short additions to journal texts: who failed, for the day's note, and which build an entry was,
// for the Markdown and postmortem of one line.

import Foundation

enum JournalFoot {
    /// ": shop, api, web …" – up to three projects with a failed deploy; empty without one.
    static func failedNames(_ list: [JournalEntry]) -> String {
        var names: [String] = []
        for e in JournalStats.outcomes(list) where e.kind == .failed && !names.contains(e.name) { names.append(e.name) }
        guard !names.isEmpty else { return "" }
        return L("; failed: ", "; fehlgeschlagen: ") + names.prefix(3).map(Demo.mask).joined(separator: ", ") + (names.count > 3 ? " …" : "")
    }

    /// Commit, deploy id and duration as list lines; empty when the entry knows none of them.
    static func ids(_ e: JournalEntry) -> String {
        var lines: [String] = []
        if let sha = e.sha, !sha.isEmpty { lines.append("- " + L("Commit", "Commit") + ": " + sha) }
        if let id = e.deployId, !id.isEmpty { lines.append("- " + L("Deploy id", "Deploy-ID") + ": " + id) }
        if let s = e.seconds, s > 0 { lines.append("- " + L("Duration", "Dauer") + ": " + Journal.duration(s)) }
        return lines.isEmpty ? "" : "\n\n" + lines.joined(separator: "\n")
    }
}
