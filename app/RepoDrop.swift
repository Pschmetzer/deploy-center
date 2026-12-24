// Deploy Center — a repository address dragged onto the window: pick which project without a known repository it
// belongs to, then the usual "Link repo" form opens with it filled in. Nothing is linked without that form.

import SwiftUI

enum RepoAddress {
    /// "owner/name" of a github.com address (with or without ".git" or a deeper path); nil for anything else.
    static func repo(_ url: URL) -> String? {
        guard url.scheme == "https" || url.scheme == "http", ["github.com", "www.github.com"].contains(url.host?.lowercased() ?? "") else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count >= 2 else { return nil }
        var name = String(parts[1])
        if name.hasSuffix(".git") { name.removeLast(4) }
        let repo = "\(parts[0])/\(name)"
        return repo.range(of: "^[A-Za-z0-9_][A-Za-z0-9_.-]*/[A-Za-z0-9_.-]+$", options: .regularExpression) == nil ? nil : repo
    }
}

struct RepoDrop: ViewModifier {
    /// The projects whose repository is not known.
    let unlinked: () -> [Item]
    let link: (Item, String) -> Void
    @State private var choice: Choice?

    private struct Choice { let repo: String; let items: [Item] }

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                guard let repo = urls.lazy.compactMap(RepoAddress.repo).first else { return false }
                let items = unlinked()
                guard !items.isEmpty else { return false }
                if items.count == 1 { link(items[0], repo) } else { choice = Choice(repo: repo, items: items) }
                return true
            }
            .confirmationDialog(L("Which project is built from \(Demo.mask(choice?.repo ?? ""))?", "Welches Projekt wird aus \(Demo.mask(choice?.repo ?? "")) gebaut?"),
                                isPresented: Binding(get: { choice != nil }, set: { if !$0 { choice = nil } }), presenting: choice) { c in
                ForEach(c.items.prefix(8), id: \.id) { i in Button(Demo.mask(i.name)) { link(i, c.repo) } }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            }
    }
}
