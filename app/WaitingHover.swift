// Deploy Center — Hover on a waiting row: who pushed, when, and how many files changed.

import Foundation

enum WaitingHover {
    /// Up to three lines: the authors, the newest commit's age, the files. Bots are named as people are.
    static func lines(_ d: Details, person: (String?) -> String? = { $0 }) -> [String] {
        var out: [String] = []
        var seen: [String] = []
        for c in d.commits { if let a = person(c.author), !a.isEmpty, !seen.contains(a) { seen.append(a) } }
        let n = d.commits.count
        if n > 0 {
            let who = seen.prefix(3).joined(separator: ", ") + (seen.count > 3 ? " …" : "")
            out.append(who.isEmpty ? plural(n, "commit", "commits") : L("\(plural(n, "commit", "commits")) by \(who)", "\(plural(n, "Commit", "Commits")) von \(who)"))
        }
        if let newest = d.commits.map(\.at).max() {
            let date = Date(timeIntervalSince1970: newest)
            out.append(L("Newest: ", "Neuester: ") + Row.ago(date))
        }
        if d.files > 0 {
            out.append(L(plural(d.files, "file", "files") + ", +\(d.additions) −\(d.deletions) lines",
                         plural(d.files, "Datei", "Dateien") + ", +\(d.additions) −\(d.deletions) Zeilen"))
        }
        if d.docsOnly { out.append(L("Docs only", "Nur Doku")) }
        return out
    }

    /// The waiting pull requests by title, five at most; the list already carries them, so this needs no read.
    static func titles(_ list: [ShippedPR]?, scrub: (String) -> String = { $0 }) -> [String] {
        let all = list ?? []
        return all.prefix(5).map { "#\($0.n) " + scrub($0.title) }
            + (all.count > 5 ? [L("+ \(all.count - 5) more", "+ \(all.count - 5) weitere")] : [])
    }

    /// The same read the details sheet makes (shared one-minute cache), only for a project with a repo and waiting commits.
    /// Below this many GitHub requests left in the hour, hovering does not spend any: the details sheet and the counts need them.
    static let budgetFloor = 500
    /// A read that failed is not repeated for every pass of the pointer: five minutes of quiet per repo and commit.
    @MainActor private static var failedUntil: [String: Date] = [:]

    @MainActor static func load(_ item: Item, budgetRemaining: Int? = nil) async -> [String] {
        guard let repo = item.repo, item.hasNewCommits else { return [] }
        let prs = titles(item.pendingList) { Demo.on ? Demo.scrub($0, items: [item]) : $0 }
        let ck = "\(repo)|\(item.lastSha ?? "")|\(item.ref ?? item.headSha ?? "main")"
        if let hit = DetailsCache.hit(ck) { return prs + lines(hit, person: Demo.person) }
        if let r = budgetRemaining, r < budgetFloor { return prs }
        if let until = failedUntil[ck], until > Date() { return prs }
        guard let d = try? await Tool.json(["details", repo, item.lastSha ?? "", item.ref ?? item.headSha ?? "main"], as: Details.self) else {
            failedUntil[ck] = Date().addingTimeInterval(300)
            return prs
        }
        DetailsCache.put(ck, d)
        return prs + lines(d, person: Demo.person)
    }
}
