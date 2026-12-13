// Deploy Center — the local checkout of a project: the row menu offers its folder, a Terminal there and Claude.
// The folders come from `deploys repos last --json` (no network), matched by the origin in their git config.

import SwiftUI

enum LocalCheckout {
    /// The URL of the "origin" remote in the text of a .git/config.
    static func originURL(_ config: String) -> String? {
        var inOrigin = false
        for raw in config.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { inOrigin = line == "[remote \"origin\"]"; continue }
            guard inOrigin, let eq = line.firstIndex(of: "="),
                  line[..<eq].trimmingCharacters(in: .whitespaces) == "url" else { continue }
            return line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// The checkout whose origin is this repo ("owner/name"); case does not matter.
    static func path(for repo: String?, in origins: [String: String]) -> String? {
        guard let repo, let want = RepoLink.normalize(repo)?.lowercased() else { return nil }
        return origins[want]
    }

    /// Repo -> folder, for the checkouts that have a git config folder (the main checkouts).
    nonisolated static func origins(paths: [String]) -> [String: String] {
        var out: [String: String] = [:]
        for p in paths.sorted() {
            guard let c = try? String(contentsOfFile: p + "/.git/config", encoding: .utf8),
                  let url = originURL(c), let repo = RepoLink.normalize(url)?.lowercased() else { continue }
            if out[repo] == nil { out[repo] = p }
        }
        return out
    }
}

extension LocalCheckout {
    /// "Belongs to the project shop (live at shop.example.com)" for a folder that is the checkout of a
    /// project; nil for any other folder. So nobody archives the sources of a running site by accident.
    static func belongs(folder: String, projects: [(name: String, repo: String?, address: String?)], mask: (String) -> String = { $0 }) -> String? {
        guard let repo = origins(paths: [folder]).keys.first else { return nil }
        let mine = projects.filter { $0.repo.flatMap(RepoLink.normalize)?.lowercased() == repo }
        guard let first = mine.first else { return nil }
        let names = mine.map { mask($0.name) }.joined(separator: ", ")
        guard let a = first.address, !a.isEmpty else { return L("Belongs to the project \(names)", "Gehört zum Projekt \(names)") }
        return L("Belongs to the project \(names), live at \(mask(a))", "Gehört zum Projekt \(names), läuft live unter \(mask(a))")
    }
}

@MainActor
final class LocalCheckouts: ObservableObject {
    static let shared = LocalCheckouts()
    @Published private(set) var origins: [String: String] = [:]
    private var loadedAt: Date?

    /// The last repos run, at most every ten minutes; no fetch.
    func loadIfOld() async {
        if let at = loadedAt, Date().timeIntervalSince(at) < 600 { return }
        loadedAt = Date()
        guard let r = try? await Tool.json(["repos", "last", "--json"], as: RepoCareReport.self, timeout: 60) else { return }
        let paths = r.repos.map(\.path)
        origins = await Task.detached { LocalCheckout.origins(paths: paths) }.value
    }
}

/// Part of a project's row menu; nothing when this Mac has no checkout of it.
struct LocalCheckoutMenu: View {
    let repo: String?
    @ObservedObject private var all = LocalCheckouts.shared

    var body: some View {
        if let path = LocalCheckout.path(for: repo, in: all.origins) {
            Menu(L("Local folder", "Lokaler Ordner")) {
                Button(L("Show in Finder", "Im Finder zeigen")) { ClaudeLink.showInFinder(path) }
                Button(L("Open in Terminal", "Im Terminal öffnen")) { ClaudeLink.openInTerminal(path) }
                Button(L("Open in Claude", "In Claude öffnen")) { ClaudeLink.open(prompt: ClaudeLink.continuePrompt(path: path)) }
            }
        }
    }
}
