// Favourite repos (always open, on top of the list) and alias names for repo headers.
// Both are stored in UserDefaults by MainWindow (@AppStorage "favoriteRepos" / "repoAliases"), keyed by RepoGroup.key.
import Foundation

enum RepoFavorites {
    /// "a\nb" → {"a", "b"}: the stored keys, one per line.
    static func parse(_ raw: String) -> Set<String> {
        Set(raw.split(separator: "\n").map { RepoGroup.key(String($0)) }.filter { !$0.isEmpty })
    }
    static func encode(_ keys: Set<String>) -> String { keys.sorted().joined(separator: "\n") }

    static func isFavorite(_ repo: String?, _ favorites: Set<String>) -> Bool {
        guard let repo else { return false }
        return favorites.contains(RepoGroup.key(repo))
    }

    /// Rows of favourite repos move to the top, each repo together (so it keeps its header); the order is kept otherwise.
    static func lift(_ rows: [Item], favorites: Set<String>) -> [Item] {
        guard !favorites.isEmpty else { return rows }
        let fav = rows.filter { isFavorite($0.repo, favorites) }
        guard !fav.isEmpty else { return rows }
        return RepoGroup.cluster(fav) + rows.filter { !isFavorite($0.repo, favorites) }
    }

    /// Folded repos minus the favourites: a favourite is always open.
    static func unfavoritedCollapsed(_ collapsed: Set<String>, favorites: Set<String>) -> Set<String> {
        collapsed.filter { !favorites.contains(RepoGroup.key($0)) }
    }

    // MARK: Aliases

    static func parseAliases(_ raw: String) -> [String: String] {
        guard let d = raw.data(using: .utf8), let m = try? JSONDecoder().decode([String: String].self, from: d) else { return [:] }
        return m
    }
    static func encodeAliases(_ m: [String: String]) -> String {
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        return (try? e.encode(m)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
    /// Sets or (with an empty name) removes the alias of a repo.
    static func setAlias(_ name: String, for repo: String, in m: [String: String]) -> [String: String] {
        var out = m
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        out[RepoGroup.key(repo)] = n.isEmpty ? nil : n
        return out
    }
    static func alias(_ repo: String, _ m: [String: String]) -> String? { m[RepoGroup.key(repo)] }
    /// The header name: the alias when there is one, else the repo.
    static func display(_ repo: String, _ m: [String: String]) -> String { alias(repo, m) ?? repo }
}
