// Deploy Center for iPhone — Who wrote the waiting commits, when, and how big the change is (IDEEN-72 B31, B33).
// Read from the GitHub compare answer the app already fetches; it asks for nothing more.

import Foundation

struct PendingInfo: Codable, Equatable {
    struct Commit: Codable, Equatable { let author: String; let at: Date?; let title: String }
    /// Newest first, at most 20.
    var commits: [Commit]
    var files: Int
    var additions: Int
    var deletions: Int
    /// GitHub lists at most 300 files in a compare: the sums are then a minimum.
    var filesCapped: Bool

    static func parse(_ compare: JSON?, newest: [JSON]) -> PendingInfo? {
        guard let compare else { return nil }
        let list = (compare["files"] as? [JSON]) ?? []
        let commits = newest.suffix(20).reversed().map {
            Commit(author: $0.str("commit.author.name") ?? $0.str("author.login") ?? "?", at: isoDate($0.str("commit.committer.date")), title: firstLine($0.str("commit.message")) ?? "")
        }
        return PendingInfo(commits: commits, files: list.count, additions: list.reduce(0) { $0 + ($1.int("additions") ?? 0) },
                           deletions: list.reduce(0) { $0 + ($1.int("deletions") ?? 0) }, filesCapped: list.count >= 300)
    }

    /// "12 files, +340 −58"; a minimum when GitHub cut the list.
    var diffText: String? {
        guard files > 0 else { return nil }
        let n = "\(files)\(filesCapped ? "+" : "")"
        return L("\(n) files, +\(additions) −\(deletions)", "\(n) Dateien, +\(additions) −\(deletions)")
    }
    /// A change this large is worth a second look before it goes live.
    var big: Bool { files >= 50 || additions + deletions >= 2000 }
}
