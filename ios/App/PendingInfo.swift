// Deploy Center for iPhone — Who wrote the waiting commits, when, and how big the change is (IDEEN-72 B31, B33).
// Read from the GitHub compare answer the app already fetches; it asks for nothing more.

import Foundation

struct PendingInfo: Codable, Equatable {
    struct Commit: Codable, Equatable {
        let author: String; let at: Date?; let title: String
        /// The full commit id, when GitHub gave one: for links and stable row ids.
        var sha: String? = nil
        /// Names from "Co-authored-by:" lines of the message (pair commits); nil in answers cached before.
        var coAuthors: [String]? = nil
        /// The author's GitHub login, when GitHub knows the account: to tell a person their own commits.
        var login: String? = nil
        /// GitHub verified the commit's signature; nil when not said (answers cached before).
        var verified: Bool? = nil
    }
    /// Newest first, at most 20.
    var commits: [Commit]
    var files: Int
    var additions: Int
    var deletions: Int
    /// GitHub lists at most 300 files in a compare: the sums are then a minimum.
    var filesCapped: Bool
    /// What the change touches (SupplyChain.hints); nil in answers cached before.
    var hints: [SupplyChain.PathHint]? = nil

    static func parse(_ compare: JSON?, newest: [JSON]) -> PendingInfo? {
        guard let compare else { return nil }
        let list = (compare["files"] as? [JSON]) ?? []
        let commits = newest.suffix(20).reversed().map {
            Commit(author: $0.str("commit.author.name") ?? $0.str("author.login") ?? unknownAuthor, at: isoDate($0.str("commit.committer.date")),
                   title: firstLine($0.str("commit.message")) ?? "", sha: $0.str("sha"), coAuthors: coAuthors($0.str("commit.message")),
                   login: $0.str("author.login"), verified: $0[path: "commit.verification.verified"] as? Bool)
        }
        // A renamed file counts under both names: moving a workflow away changes the pipeline too.
        let paths = list.flatMap { [$0.str("filename"), $0.str("previous_filename")].compactMap { $0 } }
        let messages = (((compare["commits"] as? [JSON]) ?? []) + newest).compactMap { $0.str("commit.message") }
        return PendingInfo(commits: commits, files: list.count, additions: list.reduce(0) { $0 + ($1.int("additions") ?? 0) },
                           deletions: list.reduce(0) { $0 + ($1.int("deletions") ?? 0) }, filesCapped: list.count >= 300,
                           hints: SupplyChain.hints(paths: paths, messages: messages))
    }

    /// "Worth a look" in the project's detail; the bot-only line only when every waiting commit is in `commits`.
    func worthALook(pending: Int?) -> [String] {
        let h = hints ?? []
        let bots = (pending ?? .max) <= commits.count ? SupplyChain.botsOnlyLine(SupplyChain.authors(commits.map(\.author)), hints: h) : nil
        return h.map(\.text) + [bots].compactMap { $0 }
    }

    /// The name shown for a commit whose author GitHub does not know.
    static var unknownAuthor: String { L("unknown", "unbekannt") }

    /// The names in the "Co-authored-by: Name <mail>" trailers of a commit message, each once, in order; nil when there are none.
    static func coAuthors(_ message: String?) -> [String]? {
        guard let message else { return nil }
        var out: [String] = []
        for line in message.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.lowercased().hasPrefix("co-authored-by:") else { continue }
            var name = String(t.dropFirst("co-authored-by:".count))
            if let lt = name.firstIndex(of: "<") { name = String(name[..<lt]) }
            name = name.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty && !out.contains(name) { out.append(name) }
        }
        return out.isEmpty ? nil : out
    }

    /// "12 files, +340 −58"; a minimum when GitHub cut the list.
    var diffText: String? {
        guard files > 0 else { return nil }
        let n = "\(files)\(filesCapped ? "+" : "")"
        return L("\(n) files, +\(additions) −\(deletions)", "\(n) Dateien, +\(additions) −\(deletions)")
    }
    /// The same for VoiceOver: "12 files, 340 lines added, 58 removed" instead of signs read out as "plus" and "minus".
    var diffSpoken: String? {
        guard files > 0 else { return nil }
        let f = filesCapped ? L("more than \(files) files", "mehr als \(files) Dateien") : plural(files, ("file", "Datei"), ("files", "Dateien"))
        let added = plural(additions, ("line added", "Zeile hinzugefügt"), ("lines added", "Zeilen hinzugefügt"))
        return f + ", " + added + ", " + L("\(deletions) removed", "\(deletions) entfernt")
    }
    /// A change this large is worth a second look before it goes live.
    var big: Bool { files >= 50 || additions + deletions >= 2000 }
}
